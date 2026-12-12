import Foundation
import Combine
import UniformTypeIdentifiers

@MainActor
final class ConversationViewModel: ObservableObject {
    struct State: Equatable {
        var title = "Чат"
        var messages: [Message] = []
        var inputText = ""
        var isLoading = false
        var isSending = false
        var isLoadingOlder = false
        var nextCursor: String?
        var historyFilter: MessageHistoryFilter?
        var isUploadingFile = false
        var canSendFiles = false
        var isDownloadingFile = false
        var downloadedFileURL: URL?
        var keyTrustChanges: [KeyTrustChange] = []
        var isApprovingKeyTrust = false
        var isConnected = false
        var errorMessage: String?
        var subtitle: String?
    }

    enum Action {
        case start
        case inputChanged(String)
        case send
        case retry(Message)
        case loadOlder
        case fileSelected(URL)
        case download(Message)
        case dismissDownload
        case approveKeyTrust
        case setHistoryFilter(MessageHistoryFilter?)
    }

    @Published private(set) var state = State()

    private let chat: Chat?
    private let peer: User?
    private let messageRepository: any MessageRepository
    private let userRepository: any UserRepository
    private var eventsTask: Task<Void, Never>?
    private var resolvedChatID: String?
    private var effectivePeerID: String?
    private var presenceSnapshot: Set<String>?
    private var didStart = false
    private var pendingFilterRefresh = false
    var groupChatID: String? { chat?.kind == .group ? chat?.id : nil }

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
            self.effectivePeerID = peer.id.lowercased()
            self.state.title = peer.username
            self.state.subtitle = peer.online ? "в сети" : "не в сети"
        } else if let chat {
            self.effectivePeerID = chat.kind == .direct ? chat.peerUserID?.lowercased() : nil
            self.state.title = chat.displayTitle
            self.state.canSendFiles = chat.kind == .group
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
        case .loadOlder:
            loadOlder()
        case .fileSelected(let url):
            sendFile(url)
        case .download(let message):
            download(message)
        case .dismissDownload:
            if let url = state.downloadedFileURL {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
            state.downloadedFileURL = nil
        case .approveKeyTrust:
            approveKeyTrust()
        case .setHistoryFilter(let filter):
            state.historyFilter = filter
            state.nextCursor = nil
            if didStart {
                if state.isLoading { pendingFilterRefresh = true } else { refreshHistory() }
            }
        }
    }

    private func start() {
        guard !didStart else { return }
        didStart = true
        observeEvents()
        Task { [weak self] in
            guard let self else { return }
            self.state.isLoading = true
            defer {
                self.state.isLoading = false
                if self.pendingFilterRefresh {
                    self.pendingFilterRefresh = false
                    self.refreshHistory()
                }
            }
            let filter = self.state.historyFilter
            self.state.isConnected = await self.messageRepository.isConnected()
            await self.resolveChatID()
            await self.refreshKeyTrustChanges()
            self.applyPresenceSnapshot()
            if let chatID = self.resolvedChatID {
                self.state.messages = await self.messageRepository.cachedMessages(chatID: chatID)
            }
            do {
                let page = try await self.messageRepository.history(
                    chatID: self.chat?.id,
                    recipientID: self.chat == nil ? self.effectivePeerID : nil,
                    before: nil,
                    limit: 100,
                    filter: filter
                )
                guard self.state.historyFilter == filter else { return }
                self.state.nextCursor = page.nextCursor
                if page.conversationExists { self.state.canSendFiles = true }
                if self.resolvedChatID == nil, let first = page.messages.first {
                    self.resolvedChatID = first.chatID
                    await self.refreshKeyTrustChanges()
                }
                if self.chat?.kind == .direct, self.effectivePeerID == nil {
                    let currentUser = await self.userRepository.currentUser()
                    if let currentUserID = currentUser?.id,
                       let peerMessage = page.messages.first(where: { $0.senderID != currentUserID }) {
                        self.effectivePeerID = peerMessage.senderID.lowercased()
                        self.applyPresenceSnapshot()
                    }
                }
                if let chatID = self.resolvedChatID {
                    self.state.messages = filter == nil
                        ? await self.messageRepository.cachedMessages(chatID: chatID) : page.messages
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
        }
    }

    private func loadOlder() {
        guard let cursor = state.nextCursor, !state.isLoadingOlder, !state.isLoading else { return }
        let filter = state.historyFilter
        state.isLoadingOlder = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isLoadingOlder = false }
            do {
                let page = try await self.messageRepository.history(
                    chatID: self.chat?.id,
                    recipientID: self.chat == nil ? self.effectivePeerID : nil,
                    before: cursor,
                    limit: 100,
                    filter: filter
                )
                guard self.state.historyFilter == filter, self.state.nextCursor == cursor else { return }
                self.state.nextCursor = page.nextCursor
                if filter != nil {
                    let existingIDs = Set(self.state.messages.map(\.id))
                    self.state.messages = page.messages.filter { !existingIDs.contains($0.id) } + self.state.messages
                } else if let chatID = self.resolvedChatID {
                    self.state.messages = await self.messageRepository.cachedMessages(chatID: chatID)
                }
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func refreshHistory() {
        guard !state.isLoading else { return }
        state.isLoading = true
        let filter = state.historyFilter
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.state.isLoading = false
                if self.pendingFilterRefresh {
                    self.pendingFilterRefresh = false
                    self.refreshHistory()
                }
            }
            do {
                let page = try await self.messageRepository.history(chatID: self.chat?.id,
                                                                    recipientID: self.chat == nil ? self.effectivePeerID : nil,
                                                                    before: nil, limit: 100, filter: filter)
                guard self.state.historyFilter == filter else { return }
                self.state.nextCursor = page.nextCursor
                if filter != nil {
                    self.state.messages = page.messages
                } else if let chatID = self.resolvedChatID {
                    self.state.messages = await self.messageRepository.cachedMessages(chatID: chatID)
                }
                self.state.errorMessage = nil
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func sendFile(_ url: URL) {
        guard !state.isUploadingFile, state.canSendFiles, let chatID = resolvedChatID else { return }
        state.isUploadingFile = true
        #if os(iOS)
        let access = url.startAccessingSecurityScopedResource()
        #endif
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isUploadingFile = false }
            #if os(iOS)
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            #endif
            do {
                let mime = self.fileMIME(url)
                if let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   fileSize + 16 > 25 * 1024 * 1024 { throw AppError.unsupportedPayload }
                let bytes = try Data(contentsOf: url)
                _ = try await self.messageRepository.sendFile(bytes, name: url.lastPathComponent,
                                                              mime: mime, chatID: chatID)
                self.state.errorMessage = nil
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func fileMIME(_ url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    private func download(_ message: Message) {
        guard !state.isDownloadingFile else { return }
        state.isDownloadingFile = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isDownloadingFile = false }
            do {
                self.state.downloadedFileURL = try await self.messageRepository.downloadFile(message)
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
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
                case .presenceSnapshot(let userIDs):
                    self.presenceSnapshot = Set(userIDs)
                    self.applyPresenceSnapshot()
                case .presenceChanged(let userID, let online):
                    if online {
                        self.presenceSnapshot?.insert(userID)
                    } else {
                        self.presenceSnapshot?.remove(userID)
                    }
                    self.updatePresence(userID: userID, online: online)
                case .keyTrustRequired(let changes):
                    if let chatID = self.resolvedChatID, changes.contains(where: { $0.chatID == chatID }) {
                        self.state.keyTrustChanges = changes.filter { $0.chatID == chatID }
                    }
                case .syncFinished:
                    self.refreshHistory()
                case .chatInvalidated:
                    if let chatID = self.resolvedChatID {
                        let cached = await self.messageRepository.cachedMessages(chatID: chatID)
                        if let filter = self.state.historyFilter {
                            self.state.messages = cached.filter { self.matches($0, filter: filter) }
                        } else {
                            self.state.messages = cached
                        }
                    }
                }
            }
        }
    }

    private func reloadIfNeeded(chatID: String) async {
        if resolvedChatID == nil {
            if let chat, chat.id == chatID {
                resolvedChatID = chatID
            } else if let peer, let currentUser = await userRepository.currentUser(),
                      DirectChatID.make(firstUserID: currentUser.id, secondUserID: peer.id) == chatID {
                resolvedChatID = chatID
            }
        }
        guard resolvedChatID == chatID else { return }
        let cached = await messageRepository.cachedMessages(chatID: chatID)
        if let filter = state.historyFilter {
            state.messages = cached.filter { matches($0, filter: filter) }
        } else {
            state.messages = cached
        }
        if let last = state.messages.last(where: { !$0.isOutgoing && !$0.id.hasPrefix("local-") }) {
            await messageRepository.markAsRead(chatID: chatID, upToMessageID: last.id)
        }
    }

    private func matches(_ message: Message, filter: MessageHistoryFilter) -> Bool {
        if let senderID = filter.senderID, message.senderID != senderID { return false }
        if let type = filter.type, message.type != type { return false }
        if let from = filter.fromMilliseconds, message.createdAt.unixMilliseconds < from { return false }
        if let until = filter.untilMilliseconds, message.createdAt.unixMilliseconds > until { return false }
        return true
    }

    private func updatePresence(userID: String, online: Bool) {
        guard effectivePeerID == userID.lowercased() else { return }
        state.subtitle = online ? "в сети" : "не в сети"
    }

    private func applyPresenceSnapshot() {
        guard let peerID = effectivePeerID, let snapshot = presenceSnapshot else { return }
        state.subtitle = snapshot.contains(peerID) ? "в сети" : "не в сети"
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

    private func refreshKeyTrustChanges() async {
        guard let chatID = resolvedChatID else {
            state.keyTrustChanges = []
            return
        }
        state.keyTrustChanges = await messageRepository.keyTrustChanges(chatID: chatID)
    }

    private func approveKeyTrust() {
        guard !state.isApprovingKeyTrust, !state.keyTrustChanges.isEmpty else { return }
        state.isApprovingKeyTrust = true
        let changes = state.keyTrustChanges
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isApprovingKeyTrust = false }
            do {
                for change in changes {
                    try await self.messageRepository.approveKeyTrustChange(change)
                }
                if let chatID = self.resolvedChatID {
                    self.state.keyTrustChanges = await self.messageRepository.keyTrustChanges(chatID: chatID)
                    if self.state.keyTrustChanges.isEmpty,
                       let failed = self.state.messages.last(where: {
                           $0.chatID == chatID && $0.isOutgoing && $0.status == .failed
                       }) {
                        try await self.messageRepository.retryFailed(messageID: failed.id, chatID: chatID)
                    }
                }
                self.state.errorMessage = nil
            } catch {
                self.state.errorMessage = error.localizedDescription
                await self.refreshKeyTrustChanges()
            }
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
                await self.refreshKeyTrustChanges()
                self.state.canSendFiles = true
                self.state.messages = await self.messageRepository.cachedMessages(chatID: message.chatID)
            } catch {
                self.state.errorMessage = error.localizedDescription
                if self.state.inputText.isEmpty {
                    self.state.inputText = text
                }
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
