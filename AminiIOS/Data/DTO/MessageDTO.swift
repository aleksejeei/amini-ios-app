import Foundation

struct MessageDTO: Decodable {
    let id: String
    let chatID: String
    let senderID: String
    let senderDeviceID: String
    let clientMessageID: String
    let seq: Int64?
    let type: String
    let data: String?
    let iv: String?
    let key: String?
    let mentions: [String]
    let createdAt: Int64
    let available: Bool
    let status: String?

    enum CodingKeys: String, CodingKey {
        case id
        case chatID = "chat_id"
        case senderID = "sender_id"
        case senderDeviceID = "sender_device_id"
        case clientMessageID = "client_msg_id"
        case seq
        case type
        case data
        case iv
        case key
        case mentions
        case createdAt = "created_at"
        case available
        case status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        chatID = try container.decode(String.self, forKey: .chatID)
        senderID = try container.decode(String.self, forKey: .senderID)
        senderDeviceID = try container.decode(String.self, forKey: .senderDeviceID).lowercased()
        clientMessageID = try container.decode(String.self, forKey: .clientMessageID).lowercased()
        seq = try container.decodeIfPresent(Int64.self, forKey: .seq)
        type = try container.decode(String.self, forKey: .type)
        data = try container.decodeIfPresent(String.self, forKey: .data)
        iv = try container.decodeIfPresent(String.self, forKey: .iv)
        key = try container.decodeIfPresent(String.self, forKey: .key)
        mentions = try container.decodeIfPresent([String].self, forKey: .mentions) ?? []
        createdAt = try container.decode(Int64.self, forKey: .createdAt)
        available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? true
        status = try container.decodeIfPresent(String.self, forKey: .status)
    }
}

struct HistoryResponseDTO: Decodable {
    let items: [MessageDTO]
    let next_cursor: String?
}

struct SyncEventDTO: Decodable {
    let seq: Int64
    let type: String
    let payload: JSONValue
}

struct SyncResponseDTO: Decodable {
    let events: [SyncEventDTO]
    let last_seq: Int64
    let has_more: Bool
}

struct WSMessageKeyDTO: Codable {
    let device_id: String
    let key: String
}

struct WSMessagePayloadDTO: Codable {
    let client_msg_id: String
    let to: String?
    let chat_id: String?
    let type: String
    let data: String
    let iv: String
    let keys: [WSMessageKeyDTO]
    let mentions: [String]
}

struct WSAckPayloadDTO: Encodable {
    let message_id: String
}

struct WSReadPayloadDTO: Encodable {
    let chat_id: String
    let up_to_message_id: String
}

struct WSAuthPayloadDTO: Encodable {
    let token: String
}

struct EmptyPayloadDTO: Encodable {}

struct WSMessageSavedPayloadDTO: Decodable {
    let client_msg_id: String
    let message_id: String
    let chat_id: String
    let seq: Int64?
    let created_at: Int64?
    let status: String?
    let duplicate: Bool?

    enum CodingKeys: String, CodingKey {
        case client_msg_id
        case message_id
        case chat_id
        case seq
        case created_at
        case status
        case duplicate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        client_msg_id = try container.decode(String.self, forKey: .client_msg_id).lowercased()
        message_id = try container.decode(String.self, forKey: .message_id)
        chat_id = try container.decode(String.self, forKey: .chat_id)
        seq = try container.decodeIfPresent(Int64.self, forKey: .seq)
        created_at = try container.decodeIfPresent(Int64.self, forKey: .created_at)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        duplicate = try container.decodeIfPresent(Bool.self, forKey: .duplicate)
    }
}

struct WSStatusUpdatePayloadDTO: Decodable {
    let message_id: String
    let chat_id: String
    let status: String
    let by: String
    let at: Int64
}

struct WSUnreadUpdatePayloadDTO: Decodable {
    let chat_id: String
    let count: Int
}


struct WSPresencePayloadDTO: Decodable {
    let user_id: String
    let online: Bool
}

struct WSNotificationPayloadDTO: Decodable {
    let chat_id: String
    let message_id: String
    let sender_id: String
    let priority: String
}

struct WSGroupUpdatedPayloadDTO: Decodable {
    let chat_id: String
    let action: String
    let name: String?
    let user_id: String?
    let role: String?
}

struct WSDeviceEventPayloadDTO: Decodable {
    let event: String
    let device_id: String
    let fingerprint: String?
}

struct WSAuthOKPayloadDTO: Decodable {
    let user_id: String
    let device_id: String
    let session_id: String
    let last_seq: Int64?
    let online_list: [String]?
}
