import Foundation
import Combine

@MainActor
final class ChatListViewModel: ObservableObject {
    struct State: Equatable {
        var chats: [Chat] = []
        var isLoading = false
        var isRefreshing = false
        var isConnected = false
        var errorMessage: String?
    }

    @Published private(set) var state = State()

    private let chatRepository: any ChatRepository
    private let messageRepository: any MessageRepository
    private var eventsTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    init(chatRepository: any ChatRepository, messageRepository: any MessageRepository) {
        self.chatRepository = chatRepository
        self.messageRepository = messageRepository
    }

    deinit {
        eventsTask?.cancel()
        refreshTask?.cancel()
    }

    func start() {
        if eventsTask == nil {
            let stream = messageRepository.events()
            eventsTask = Task { [weak self] in
                for await event in stream {
                    guard let self else { return }
                    self.handle(event)
                }
            }
        }
        loadCachedThenRefresh()
    }

    func refresh() {
        loadCachedThenRefresh()
    }

    func toggleMute(_ chat: Chat) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.chatRepository.setNotificationsMuted(!chat.notificationsMuted, chatID: chat.id)
                if let index = self.state.chats.firstIndex(where: { $0.id == chat.id }) {
                    self.state.chats[index].notificationsMuted.toggle()
                }
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func loadCachedThenRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            self.state.isLoading = self.state.chats.isEmpty
            self.state.isRefreshing = true
            self.state.isConnected = await self.messageRepository.isConnected()
            let cached = await self.chatRepository.cachedChats()
            if !cached.isEmpty {
                self.state.chats = cached
            }
            do {
                let chats = try await self.chatRepository.chats()
                self.state.chats = chats
                self.state.errorMessage = nil
            } catch {
                if self.state.chats.isEmpty {
                    self.state.errorMessage = error.localizedDescription
                }
            }
            self.state.isLoading = false
            self.state.isRefreshing = false
        }
    }

    private func handle(_ event: MessageRepositoryEvent) {
        switch event {
        case .messageUpserted(let message):
            updatePreview(with: message)
        case .chatInvalidated, .syncFinished:
            refresh()
        case .connectionChanged(let connected):
            state.isConnected = connected
        case .presenceSnapshot, .presenceChanged, .keyTrustRequired:
            break
        }
    }

    private func updatePreview(with message: Message) {
        if let index = state.chats.firstIndex(where: { $0.id == message.chatID }) {
            let currentDate = state.chats[index].lastMessageAt
            guard currentDate == nil || message.createdAt >= (currentDate ?? .distantPast) else { return }
            state.chats[index].lastMessagePreview = message.displayText
            state.chats[index].lastMessageAt = message.createdAt
            state.chats.sort { left, right in
                let leftDate = left.lastMessageAt ?? left.createdAt ?? .distantPast
                let rightDate = right.lastMessageAt ?? right.createdAt ?? .distantPast
                if leftDate != rightDate { return leftDate > rightDate }
                return left.displayTitle.localizedCaseInsensitiveCompare(right.displayTitle) == .orderedAscending
            }
        } else {
            refresh()
        }
    }
}
