import Foundation

struct MessageDTO: Decodable {
    let id: String
    let chatID: String
    let senderID: String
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
        clientMessageID = try container.decode(String.self, forKey: .clientMessageID)
        seq = try container.decodeIfPresent(Int64.self, forKey: .seq)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? "text"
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

struct WSMessageKeyDTO: Encodable {
    let device_id: String
    let key: String
}

struct WSMessagePayloadDTO: Encodable {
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
}

struct WSStatusUpdatePayloadDTO: Decodable {
    let message_id: String
    let chat_id: String
    let status: String
    let by: String?
    let at: Int64?
}

struct WSAuthOKPayloadDTO: Decodable {
    let user_id: String
    let device_id: String
    let session_id: String
    let last_seq: Int64?
    let online_list: [String]?
}
