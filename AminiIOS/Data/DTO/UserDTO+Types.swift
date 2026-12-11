import Foundation

struct UserSearchResponseDTO: Decodable {
    let items: [UserDTO]
    let next_cursor: String?
}

struct DeviceKeyDTO: Decodable {
    let device_id: String
    let pubkey: String
    let fingerprint: String?
}

struct UserKeysResponseDTO: Decodable {
    let user_id: String
    let devices: [DeviceKeyDTO]
}

struct DeviceDTO: Decodable {
    let deviceID: String
    let name: String?
    let fingerprint: String?
    let createdAt: Int64?
    let revokedAt: Int64?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = container.firstString(["device_id", "id"]) else {
            throw DecodingError.keyNotFound(
                AnyCodingKey(stringValue: "device_id"),
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Device id is missing")
            )
        }
        deviceID = id
        name = container.firstString(["name", "device_name"])
        fingerprint = container.firstString(["fingerprint", "key_fingerprint"])
        createdAt = container.firstInt64(["created_at"])
        revokedAt = container.firstInt64(["revoked_at"])
    }
}

struct DevicesResponseDTO: Decodable {
    let items: [DeviceDTO]

    init(from decoder: Decoder) throws {
        if let array = try? decoder.singleValueContainer().decode([DeviceDTO].self) {
            items = array
            return
        }
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        if let value = try? container.decode([DeviceDTO].self, forKey: AnyCodingKey(stringValue: "items")) {
            items = value
        } else if let value = try? container.decode([DeviceDTO].self, forKey: AnyCodingKey(stringValue: "devices")) {
            items = value
        } else {
            items = []
        }
    }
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
