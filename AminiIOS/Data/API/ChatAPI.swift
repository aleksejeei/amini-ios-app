import Foundation

final class ChatAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func chats() async throws -> ChatListResponseDTO {
        try await http.get("/chats")
    }

    func createGroup(name: String, memberIDs: [String]) async throws -> CreateGroupResponseDTO {
        try await http.post("/groups", body: CreateGroupRequestDTO(name: name, member_ids: memberIDs))
    }

    func group(chatID: String) async throws -> GroupDTO {
        try await http.get("/groups/\(chatID)")
    }

    func setNotificationsMuted(chatID: String, muted: Bool) async throws {
        try await http.patchVoid("/chats/\(chatID)/notifications", body: MuteNotificationsRequestDTO(muted: muted))
    }

    func history(
        chatID: String?,
        recipientID: String?,
        before: String?,
        limit: Int
    ) async throws -> HistoryResponseDTO {
        var query: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let chatID {
            query.append(URLQueryItem(name: "chat_id", value: chatID))
        } else if let recipientID {
            query.append(URLQueryItem(name: "to", value: recipientID))
        }
        if let before, !before.isEmpty {
            query.append(URLQueryItem(name: "before", value: before))
        }
        return try await http.get("/history", query: query)
    }

    func sync(sinceSeq: Int64, limit: Int = 200) async throws -> SyncResponseDTO {
        try await http.get("/sync", query: [
            URLQueryItem(name: "since_seq", value: String(sinceSeq)),
            URLQueryItem(name: "limit", value: String(limit))
        ])
    }
}
