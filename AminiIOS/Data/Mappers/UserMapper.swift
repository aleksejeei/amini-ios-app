import Foundation

enum UserMapper {
    static func domain(_ dto: UserDTO) -> User {
        User(
            id: dto.id,
            username: dto.username,
            online: dto.online ?? false,
            createdAt: Date.fromUnixMilliseconds(dto.created_at)
        )
    }

    static func domain(_ dto: DeviceDTO) -> Device {
        Device(
            id: dto.deviceID,
            name: dto.name ?? "Устройство",
            fingerprint: dto.fingerprint,
            createdAt: Date.fromUnixMilliseconds(dto.createdAt),
            revokedAt: Date.fromUnixMilliseconds(dto.revokedAt)
        )
    }

    static func encryptionKey(_ dto: DeviceKeyDTO) -> DeviceEncryptionKey {
        DeviceEncryptionKey(deviceID: dto.device_id, publicKeySPKIBase64: dto.pubkey, fingerprint: dto.fingerprint)
    }
}
