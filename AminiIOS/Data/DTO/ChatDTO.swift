import Foundation

struct ChatDTO: Decodable {
    let chatID: String
    let type: String?
    let title: String?
    let peerUserID: String?
    let createdByID: String?
    let createdAt: Int64?
    let unreadCount: Int
    let notificationsMuted: Bool
    let lastMessageAt: Int64?
    let lastMessagePreview: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = container.firstString(["chat_id", "id"]) else {
            throw DecodingError.keyNotFound(
                AnyCodingKey(stringValue: "chat_id"),
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Chat id is missing")
            )
        }
        chatID = id
        type = container.firstString(["type", "kind", "chat_type"])
        title = container.firstString(["title", "name", "username", "display_name"])
        peerUserID = container.firstString(["peer_user_id", "other_user_id", "user_id", "recipient_id"])
        createdByID = container.firstString(["created_by", "creator_id"])
        createdAt = container.firstInt64(["created_at"])
        unreadCount = container.firstInt(["unread_count"]) ?? 0
        notificationsMuted = container.firstBool(["notifications_muted", "muted"]) ?? false
        lastMessageAt = container.firstInt64(["last_message_at", "updated_at"])
        lastMessagePreview = container.firstString(["last_message_preview", "preview"])
    }
}

struct ChatListResponseDTO: Decodable {
    let items: [ChatDTO]

    init(from decoder: Decoder) throws {
        if let array = try? decoder.singleValueContainer().decode([ChatDTO].self) {
            items = array
            return
        }
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        if let value = try? container.decode([ChatDTO].self, forKey: AnyCodingKey(stringValue: "items")) {
            items = value
        } else if let value = try? container.decode([ChatDTO].self, forKey: AnyCodingKey(stringValue: "chats")) {
            items = value
        } else {
            items = []
        }
    }
}

struct CreateGroupRequestDTO: Encodable {
    let name: String
    let member_ids: [String]
}

struct CreateGroupResponseDTO: Decodable {
    let chat_id: String
}

struct GroupDTO: Decodable {
    let chatID: String
    let name: String?
    let memberIDs: [String]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = container.firstString(["chat_id", "id"]) else {
            throw DecodingError.keyNotFound(
                AnyCodingKey(stringValue: "chat_id"),
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Group chat id is missing")
            )
        }
        chatID = id
        name = container.firstString(["name", "title"])

        var identifiers: [String] = []
        if let members = try? container.decode([JSONValue].self, forKey: AnyCodingKey(stringValue: "members")) {
            identifiers = members.compactMap { value in
                guard let object = value.objectValue else { return nil }
                if let userID = object["user_id"]?.stringValue ?? object["id"]?.stringValue {
                    return userID
                }
                return nil
            }
        } else if let ids = try? container.decode([String].self, forKey: AnyCodingKey(stringValue: "member_ids")) {
            identifiers = ids
        }
        memberIDs = identifiers
    }
}

struct MuteNotificationsRequestDTO: Encodable {
    let muted: Bool
}
