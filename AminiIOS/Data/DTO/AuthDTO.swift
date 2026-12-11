import Foundation

struct ConsentDTO: Encodable {
    let accepted: Bool
    let policy_version: String
}

struct RegisterRequestDTO: Encodable {
    let username: String
    let password: String
    let consent: ConsentDTO
}

struct UserDTO: Decodable {
    let id: String
    let username: String
    let online: Bool?
    let created_at: Int64?
}

struct DeviceLoginDTO: Encodable {
    let name: String?
    let device_id: String?

    static func newDevice(name: String) -> DeviceLoginDTO {
        DeviceLoginDTO(name: name, device_id: nil)
    }

    static func existing(deviceID: String) -> DeviceLoginDTO {
        DeviceLoginDTO(name: nil, device_id: deviceID)
    }
}

struct LoginRequestDTO: Encodable {
    let username: String
    let password: String
    let device: DeviceLoginDTO
}

struct LoginResponseDTO: Decodable {
    let access_token: String
    let token_type: String
    let expires_in: Int
    let device_id: String
    let user: UserDTO
}

struct RefreshResponseDTO: Decodable {
    let access_token: String
    let token_type: String?
    let expires_in: Int
}

struct ChangePasswordRequestDTO: Encodable {
    let current_password: String
    let new_password: String
}

struct EmptyResponseDTO: Decodable {}
