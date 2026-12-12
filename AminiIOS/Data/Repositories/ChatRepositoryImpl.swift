import Foundation

final class ChatRepositoryImpl: ChatRepository, @unchecked Sendable {
    private let chatAPI: ChatAPI
    private let userAPI: UserAPI
    private let sessionStore: SessionStore
    private let chatStore: LocalChatStore
    private let messageStore: LocalMessageStore

    init(chatAPI: ChatAPI, userAPI: UserAPI, sessionStore: SessionStore, chatStore: LocalChatStore, messageStore: LocalMessageStore) {
        self.chatAPI = chatAPI
        self.userAPI = userAPI
        self.sessionStore = sessionStore
        self.chatStore = chatStore
        self.messageStore = messageStore
    }

    func chats() async throws -> [Chat] {
        let response = try await chatAPI.chats()
        let remote = response.items.map(ChatMapper.domain)
        let cached = await chatStore.load()
        var merged = merge(remote: remote, cached: cached)
        merged = await enrichDirectChats(merged)
        merged = await applyCachedMessagePreviews(merged)
        await chatStore.save(merged)
        return merged
    }

    func cachedChats() async -> [Chat] {
        await chatStore.load()
    }

    func groups() async throws -> [Chat] {
        let response = try await chatAPI.groups()
        return response.items.map(ChatMapper.domain)
    }

    func createGroup(name: String, memberIDs: [String]) async throws -> Chat {
        let response = try await chatAPI.createGroup(name: name, memberIDs: memberIDs)
        let chat = Chat(id: response.chat_id, kind: .group, title: name, createdAt: Date())
        var cached = await chatStore.load()
        cached.removeAll { $0.id == chat.id }
        cached.insert(chat, at: 0)
        await chatStore.save(cached)
        return chat
    }

    func group(chatID: String) async throws -> GroupDetails {
        let dto = try await chatAPI.group(chatID: chatID)
        return ChatMapper.domain(dto)
    }

    func addMember(chatID: String, userID: String, role: GroupRole) async throws {
        guard role != .owner else { throw AppError.invalidResponse }
        try await chatAPI.addMember(chatID: chatID, userID: userID, role: role.rawValue)
    }

    func changeMemberRole(chatID: String, userID: String, role: GroupRole) async throws {
        guard role != .owner else { throw AppError.invalidResponse }
        try await chatAPI.changeMemberRole(chatID: chatID, userID: userID, role: role.rawValue)
    }

    func removeMember(chatID: String, userID: String) async throws {
        try await chatAPI.removeMember(chatID: chatID, userID: userID)
    }

    func setNotificationsMuted(_ muted: Bool, chatID: String) async throws {
        try await chatAPI.setNotificationsMuted(chatID: chatID, muted: muted)
        var cached = await chatStore.load()
        if let index = cached.firstIndex(where: { $0.id == chatID }) {
            cached[index].notificationsMuted = muted
            await chatStore.save(cached)
        }
    }

    private func merge(remote: [Chat], cached: [Chat]) -> [Chat] {
        var result = remote
        for cachedChat in cached {
            if let index = result.firstIndex(where: { $0.id == cachedChat.id }) {
                if result[index].title.isEmpty, !cachedChat.title.isEmpty {
                    result[index].title = cachedChat.title
                }
                if result[index].peerUserID == nil {
                    result[index].peerUserID = cachedChat.peerUserID
                }
                if result[index].createdByID == nil {
                    result[index].createdByID = cachedChat.createdByID
                }
                if result[index].createdAt == nil {
                    result[index].createdAt = cachedChat.createdAt
                }
                if result[index].lastMessagePreview == nil {
                    result[index].lastMessagePreview = cachedChat.lastMessagePreview
                }
                if result[index].lastMessageAt == nil {
                    result[index].lastMessageAt = cachedChat.lastMessageAt
                }
            } else if cachedChat.kind == .direct, cachedChat.lastMessageAt != nil {
                result.append(cachedChat)
            }
        }
        return sort(result)
    }

    private func applyCachedMessagePreviews(_ chats: [Chat]) async -> [Chat] {
        var result = chats
        for index in result.indices where result[index].lastMessagePreview == nil {
            let messages = await messageStore.messages(chatID: result[index].id)
            if let last = messages.last {
                result[index].lastMessagePreview = last.displayText
                result[index].lastMessageAt = last.createdAt
            }
        }
        return result
    }

    private func enrichDirectChats(_ chats: [Chat]) async -> [Chat] {
        guard let currentUserID = (await sessionStore.user())?.id else { return chats }
        var result = chats
        var directory: [UserDTO]?
        for index in result.indices {
            guard result[index].kind == .direct,
                  result[index].peerUserID == nil || result[index].title.isEmpty else {
                continue
            }

            if result[index].peerUserID == nil {
                result[index].peerUserID = try? await chatAPI.directPeer(chatID: result[index].id, currentUserID: currentUserID)
            }

            if directory == nil {
                directory = await userDirectory()
            }

            if result[index].title.isEmpty, let peerID = result[index].peerUserID {
                if let username = directory?.first(where: { $0.id == peerID })?.username {
                    result[index].title = username
                }
            }
        }
        return result
    }

    private func userDirectory() async -> [UserDTO] {
        var result: [UserDTO] = []
        var cursor: String?
        var visitedCursors = Set<String>()
        repeat {
            do {
                let response = try await userAPI.searchUsers(query: "", limit: 50, cursor: cursor)
                result.append(contentsOf: response.items)
                cursor = response.next_cursor?.isEmpty == false ? response.next_cursor : nil
                if let cursor, !visitedCursors.insert(cursor).inserted { return result }
            } catch {
                return result
            }
        } while cursor != nil
        return result
    }

    private func sort(_ chats: [Chat]) -> [Chat] {
        chats.sorted { left, right in
            let leftDate = left.lastMessageAt ?? left.createdAt
            let rightDate = right.lastMessageAt ?? right.createdAt
            switch (leftDate, rightDate) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.displayTitle.localizedCaseInsensitiveCompare(right.displayTitle) == .orderedAscending
            }
        }
    }
}
