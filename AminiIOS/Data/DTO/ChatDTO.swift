import Foundation

struct ChatDTO: Decodable {
    let chatID: String
    let type: String
    let title: String?
    let createdByID: String
    let createdAt: Int64
    let unreadCount: Int
    let notificationsMuted: Bool

    enum CodingKeys: String, CodingKey {
        case chatID = "id"
        case type, title
        case createdByID = "created_by"
        case createdAt = "created_at"
        case unreadCount = "unread_count"
        case notificationsMuted = "notifications_muted"
    }
}

struct ChatListResponseDTO: Decodable {
    let items: [ChatDTO]
}

struct CreateGroupRequestDTO: Encodable {
    let name: String
    let member_ids: [String]
}

struct CreateGroupResponseDTO: Decodable {
    let chat_id: String
}

struct GroupDTO: Decodable {
    struct Member: Decodable {
        let user_id: String
        let role: String
        let joined_at: Int64
        let visible_from_seq: Int64
        let last_read_seq: Int64
        let notifications_muted: Bool
    }

    let chatID: String
    let type: String
    let name: String?
    let createdByID: String
    let createdAt: Int64
    let members: [Member]
    var memberIDs: [String] { members.map(\.user_id) }

    enum CodingKeys: String, CodingKey {
        case chatID = "id"
        case type
        case name = "title"
        case createdByID = "created_by"
        case createdAt = "created_at"
        case members
    }
}

struct MuteNotificationsRequestDTO: Encodable {
    let muted: Bool
}

struct AddGroupMemberRequestDTO: Encodable {
    let user_id: String
    let role: String
}

struct ChangeGroupRoleRequestDTO: Encodable {
    let role: String
}
