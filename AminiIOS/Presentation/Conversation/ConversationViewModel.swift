import Foundation
import Combine

@MainActor
final class ConversationViewModel: ObservableObject {
    struct State: Equatable {
        var title = "Чат"
        var messages: [Message] = []
        var inputText = ""
        var isLoading = false
        var isSending = false
        var isConnected = false
        var errorMessage: String?
        var subtitle: String?
    }

    enum Action {
        case start
        case inputChanged(String)
        case send
        case retry(Message)
    }

    @Published private(set) var state = State()

    private let chat: Chat?
    private let peer: User?
    private let messageRepository: any MessageRepository
    private let userRepository: any UserRepository
    private var eventsTask: Task<Void, Never>?
    private var resolvedChatID: String?
    private var effectivePeerID: String?
    private var didStart = false

    init(
        chat: Chat?,
        peer: User?,
        messageRepository: any MessageRepository,
        userRepository: any UserRepository
    ) {
        self.chat = chat
        self.peer = peer
        self.messageRepository = messageRepository
        self.userRepository = userRepository
        if let peer {
            self.effectivePeerID = peer.id
            self.state.title = peer.username
            self.state.subtitle = peer.online ? "в сети" : "не в сети"
        } else if let chat {
            self.effectivePeerID = chat.kind == .direct ? chat.peerUserID : nil
            self.state.title = chat.displayTitle
        }
    }

    deinit {
        eventsTask?.cancel()
    }

    func send(_ action: Action) {
        switch action {
        case .start:
            start()
        case .inputChanged(let text):
            state.inputText = text
        case .send:
            sendMessage()
        case .retry(let message):
            retry(message)
        }
    }

    private func start() {
        guard !didStart else { return }
        didStart = true
        observeEvents()
        Task { [weak self] in
            guard let self else { return }
            self.state.isLoading = true
            self.state.isConnected = await self.messageRepository.isConnected()
            await self.resolveChatID()
            if let chatID = self.resolvedChatID {
                self.state.messages = await self.messageRepository.cachedMessages(chatID: chatID)
            }
            do {
                let history = try await self.messageRepository.history(
                    chatID: self.chat?.id,
                    recipientID: self.chat == nil ? self.effectivePeerID : nil,
                    before: nil,
                    limit: 100
                )
                if self.resolvedChatID == nil, let first = history.first {
                    self.resolvedChatID = first.chatID
                }
                if self.chat?.kind == .direct, self.effectivePeerID == nil {
                    let currentUser = await self.userRepository.currentUser()
                    if let currentUserID = currentUser?.id,
                       let peerMessage = history.first(where: { $0.senderID != currentUserID }) {
                        self.effectivePeerID = peerMessage.senderID
                    }
                }
                if let chatID = self.resolvedChatID {
                    self.state.messages = await self.messageRepository.cachedMessages(chatID: chatID)
                    if let last = self.state.messages.last(where: { !$0.isOutgoing && !$0.id.hasPrefix("local-") }) {
                        await self.messageRepository.markAsRead(chatID: chatID, upToMessageID: last.id)
                    }
                }
                self.state.errorMessage = nil
            } catch {
                if self.state.messages.isEmpty {
                    self.state.errorMessage = error.localizedDescription
                }
            }
            self.state.isLoading = false
        }
    }

    private func observeEvents() {
        guard eventsTask == nil else { return }
        let stream = messageRepository.events()
        eventsTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                switch event {
                case .messageUpserted(let message):
                    await self.reloadIfNeeded(chatID: message.chatID)
                case .connectionChanged(let connected):
                    self.state.isConnected = connected
                case .syncFinished:
                    if let chatID = self.resolvedChatID {
                        await self.reloadIfNeeded(chatID: chatID)
                    }
                case .chatInvalidated:
                    break
                }
            }
        }
    }

    private func reloadIfNeeded(chatID: String) async {
        if resolvedChatID == nil {
            resolvedChatID = chatID
        }
        guard resolvedChatID == chatID else { return }
        state.messages = await messageRepository.cachedMessages(chatID: chatID)
        if let last = state.messages.last(where: { !$0.isOutgoing && !$0.id.hasPrefix("local-") }) {
            await messageRepository.markAsRead(chatID: chatID, upToMessageID: last.id)
        }
    }

    private func resolveChatID() async {
        if let chat {
            resolvedChatID = chat.id
            return
        }
        guard let peer else { return }
        let currentUser = await userRepository.currentUser()
        if let currentUserID = currentUser?.id {
            resolvedChatID = DirectChatID.make(firstUserID: currentUserID, secondUserID: peer.id)
        }
    }

    private func sendMessage() {
        let text = state.inputText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !state.isSending else { return }
        state.isSending = true
        state.inputText = ""
        state.errorMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isSending = false }
            do {
                let message = try await self.messageRepository.sendText(
                    text,
                    chatID: self.chat?.id,
                    recipientID: self.chat == nil ? self.effectivePeerID : nil
                )
                self.resolvedChatID = message.chatID
                self.state.messages = await self.messageRepository.cachedMessages(chatID: message.chatID)
            } catch {
                self.state.errorMessage = error.localizedDescription
                if let chatID = self.resolvedChatID {
                    self.state.messages = await self.messageRepository.cachedMessages(chatID: chatID)
                }
            }
        }
    }

    private func retry(_ message: Message) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.messageRepository.retryFailed(messageID: message.id, chatID: message.chatID)
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }
}
