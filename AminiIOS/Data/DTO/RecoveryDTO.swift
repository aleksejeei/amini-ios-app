import Foundation

struct KeyBackupDTO: Decodable {
    let device_id: String
    let encrypted_blob: String
    let created_at: Int64
    let updated_at: Int64
}

struct KeyBackupsResponseDTO: Decodable {
    let items: [KeyBackupDTO]
}

struct KeyBackupRequestDTO: Encodable {
    let encrypted_blob: String
}

struct RecoveryItemDTO: Decodable {
    let message_id: String
    let seq: Int64
    let chat_id: String
    let sender_device_id: String
    let client_msg_id: String
    let type: String
    let data: String
    let iv: String
    let key: String
}

struct RecoveryPageDTO: Decodable {
    let source_device_id: String
    let target_device_id: String
    let target_fingerprint: String
    let items: [RecoveryItemDTO]
    let last_seq: Int64
    let has_more: Bool
}

struct RecoveryKeyDTO: Codable {
    let message_id: String
    let key: String
}

struct RestoreKeysRequestDTO: Codable {
    let source_device_id: String
    let target_fingerprint: String
    let keys: [RecoveryKeyDTO]
}

struct RestoreKeysResponseDTO: Decodable {
    let accepted: Int
}
