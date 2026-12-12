import Foundation

struct UserSearchResponseDTO: Decodable {
    let items: [UserDTO]
    let next_cursor: String?
}

struct DeviceKeyDTO: Decodable {
    let device_id: String
    let pubkey: String
    let fingerprint: String
}

struct UserKeysResponseDTO: Decodable {
    let user_id: String
    let devices: [DeviceKeyDTO]
}

struct DeviceDTO: Decodable {
    let deviceID: String
    let userID: String
    let name: String
    let pubkey: String
    let fingerprint: String
    let createdAt: Int64
    let lastSeenAt: Int64?
    let revokedAt: Int64?
    let current: Bool

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case userID = "user_id"
        case name, pubkey, fingerprint, current
        case createdAt = "created_at"
        case lastSeenAt = "last_seen_at"
        case revokedAt = "revoked_at"
    }
}

struct DevicesResponseDTO: Decodable {
    let items: [DeviceDTO]
}

struct RegisterDeviceKeyRequestDTO: Encodable {
    let pubkey: String
}

struct RegisterDeviceKeyResponseDTO: Decodable {
    let device_id: String
    let fingerprint: String
}

struct RenameDeviceRequestDTO: Encodable {
    let name: String
}
