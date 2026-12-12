import Foundation

final class ChatAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func chats() async throws -> ChatListResponseDTO {
        try await http.get("/chats")
    }

    func groups() async throws -> ChatListResponseDTO {
        try await http.get("/groups")
    }

    func createGroup(name: String, memberIDs: [String]) async throws -> CreateGroupResponseDTO {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let uniqueMembers = Array(Set(memberIDs))
        guard (1...100).contains(trimmed.unicodeScalars.count), uniqueMembers.count <= 49,
              uniqueMembers.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw AppError.invalidResponse }
        return try await http.post("/groups", body: CreateGroupRequestDTO(name: trimmed, member_ids: uniqueMembers))
    }

    func group(chatID: String) async throws -> GroupDTO {
        try await http.get("/groups/\(chatID)")
    }

    func addMember(chatID: String, userID: String, role: String) async throws {
        try await http.postVoid("/groups/\(chatID)/members", body: AddGroupMemberRequestDTO(user_id: userID, role: role))
    }

    func changeMemberRole(chatID: String, userID: String, role: String) async throws {
        try await http.patchVoid("/groups/\(chatID)/members/\(userID)", body: ChangeGroupRoleRequestDTO(role: role))
    }

    func removeMember(chatID: String, userID: String) async throws {
        try await http.deleteVoid("/groups/\(chatID)/members/\(userID)")
    }

    func directPeer(chatID: String, currentUserID: String) async throws -> String {
        guard DirectChatID.isDirectID(chatID) else { throw AppError.invalidResponse }
        let chat: GroupDTO = try await http.get("/chats/\(chatID)")
        guard chat.type == "direct", chat.chatID == chatID, chat.memberIDs.count == 2,
              chat.memberIDs.contains(currentUserID),
              let peer = chat.memberIDs.first(where: { $0 != currentUserID }),
              UUID(uuidString: peer) != nil,
              DirectChatID.make(firstUserID: currentUserID, secondUserID: peer) == chatID else {
            throw AppError.invalidResponse
        }
        return peer.lowercased()
    }

    func setNotificationsMuted(chatID: String, muted: Bool) async throws {
        try await http.patchVoid("/chats/\(chatID)/notifications", body: MuteNotificationsRequestDTO(muted: muted))
    }

    func history(
        chatID: String?,
        recipientID: String?,
        before: String?,
        limit: Int,
        filter: MessageHistoryFilter? = nil
    ) async throws -> HistoryResponseDTO {
        guard (1...200).contains(limit) else { throw AppError.invalidResponse }
        var query: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let chatID {
            query.append(URLQueryItem(name: "chat_id", value: chatID))
        } else if let recipientID {
            query.append(URLQueryItem(name: "to", value: recipientID))
        }
        if let before, !before.isEmpty {
            query.append(URLQueryItem(name: "before", value: before))
        }
        if let filter {
            if let senderID = filter.senderID {
                guard UUID(uuidString: senderID) != nil else { throw AppError.invalidResponse }
                query.append(URLQueryItem(name: "sender_id", value: senderID))
            }
            if let type = filter.type {
                guard type == .text || type == .file else { throw AppError.invalidResponse }
                query.append(URLQueryItem(name: "type", value: type.rawValue))
            }
            if let from = filter.fromMilliseconds {
                guard from >= 0 else { throw AppError.invalidResponse }
                query.append(URLQueryItem(name: "from", value: String(from)))
            }
            if let until = filter.untilMilliseconds {
                guard until >= 0 else { throw AppError.invalidResponse }
                query.append(URLQueryItem(name: "until", value: String(until)))
            }
        }
        return try await http.get("/history", query: query)
    }

    func sync(sinceSeq: Int64, limit: Int = 200) async throws -> SyncResponseDTO {
        guard sinceSeq >= 0, (1...500).contains(limit) else { throw AppError.invalidResponse }
        return try await http.get("/sync", query: [
            URLQueryItem(name: "since_seq", value: String(sinceSeq)),
            URLQueryItem(name: "limit", value: String(limit))
        ])
    }
}
