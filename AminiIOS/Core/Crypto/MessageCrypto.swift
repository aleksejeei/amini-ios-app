import Foundation
import CryptoKit

struct DeviceEncryptionKey: Equatable, Sendable {
    let deviceID: String
    let publicKeySPKIBase64: String
    let fingerprint: String?
}

struct WrappedDeviceKey: Equatable, Sendable {
    let deviceID: String
    let wrappedKeyBase64: String
}

struct EncryptedPayload: Equatable, Sendable {
    let dataBase64: String
    let ivBase64: String
    let wrappedKeys: [WrappedDeviceKey]
}

enum MessageCryptoError: LocalizedError, Sendable {
    case invalidCiphertext
    case invalidKey
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .invalidCiphertext: return "Повреждённое зашифрованное сообщение"
        case .invalidKey: return "Некорректный ключ сообщения"
        case .decryptionFailed: return "Не удалось расшифровать сообщение"
        }
    }
}

struct MessageCrypto: Sendable {
    private let deviceKeyManager: DeviceKeyManager

    init(deviceKeyManager: DeviceKeyManager) {
        self.deviceKeyManager = deviceKeyManager
    }

    func encryptText(_ text: String, deviceKeys: [DeviceEncryptionKey]) throws -> EncryptedPayload {
        let payload = try ClientMessagePayload.text(text).encoded()
        return try encryptPayload(payload, deviceKeys: deviceKeys)
    }

    func encryptPayload(_ payload: Data, deviceKeys: [DeviceEncryptionKey]) throws -> EncryptedPayload {
        let symmetricKey = SymmetricKey(size: .bits256)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(payload, using: symmetricKey, nonce: nonce)
        var ciphertextWithTag = Data()
        ciphertextWithTag.append(sealed.ciphertext)
        ciphertextWithTag.append(sealed.tag)

        let keyData = symmetricKey.withUnsafeBytes { Data($0) }
        var seen = Set<String>()
        let wrapped = try deviceKeys.compactMap { deviceKey -> WrappedDeviceKey? in
            guard !seen.contains(deviceKey.deviceID) else { return nil }
            seen.insert(deviceKey.deviceID)
            let encryptedKey = try deviceKeyManager.encryptKey(keyData, publicKeySPKIBase64: deviceKey.publicKeySPKIBase64)
            return WrappedDeviceKey(deviceID: deviceKey.deviceID, wrappedKeyBase64: encryptedKey.base64EncodedString())
        }

        return EncryptedPayload(
            dataBase64: ciphertextWithTag.base64EncodedString(),
            ivBase64: Data(nonce).base64EncodedString(),
            wrappedKeys: wrapped
        )
    }

    func decrypt(dataBase64: String, ivBase64: String, wrappedKeyBase64: String, deviceID: String) throws -> MessageContent {
        guard let ciphertextWithTag = Data(base64Encoded: dataBase64),
              let nonceData = Data(base64Encoded: ivBase64),
              nonceData.count == 12,
              ciphertextWithTag.count > 16 else {
            throw MessageCryptoError.invalidCiphertext
        }
        let keyData = try deviceKeyManager.decryptWrappedKey(wrappedKeyBase64, deviceID: deviceID)
        guard keyData.count == 32 else { throw MessageCryptoError.invalidKey }
        let symmetricKey = SymmetricKey(data: keyData)
        let ciphertext = Data(ciphertextWithTag.dropLast(16))
        let tag = Data(ciphertextWithTag.suffix(16))

        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            let plaintext = try AES.GCM.open(box, using: symmetricKey)
            return ClientMessagePayload.decode(plaintext)
        } catch {
            throw MessageCryptoError.decryptionFailed
        }
    }
}
