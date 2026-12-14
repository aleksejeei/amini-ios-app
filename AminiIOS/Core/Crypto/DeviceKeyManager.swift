import Foundation
import CryptoKit
import Security

enum DeviceKeyError: LocalizedError, Sendable {
    case keyGenerationFailed(String)
    case keyNotFound
    case keyImportFailed(String)
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .keyGenerationFailed(let message), .keyImportFailed(let message), .operationFailed(let message):
            return message
        case .keyNotFound:
            return "Ключ устройства не найден"
        }
    }
}

final class DeviceKeyManager: @unchecked Sendable {
    private let keyPrefix = "amini.device-key."

    static func fingerprint(_ publicKeySPKIBase64: String) throws -> String {
        guard let der = Data(base64Encoded: publicKeySPKIBase64),
              der.base64EncodedString() == publicKeySPKIBase64 else { throw MessageCryptoError.invalidKey }
        try RSASPkiCodec.validatePublicKey(der)
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    func ensureKeyPair(deviceID: String) throws {
        if try privateKey(deviceID: deviceID) != nil { return }
        try generateKeyPair(deviceID: deviceID)
    }

    func publicKeySPKIBase64(deviceID: String) throws -> String {
        guard let privateKey = try privateKey(deviceID: deviceID) else {
            throw DeviceKeyError.keyNotFound
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw DeviceKeyError.operationFailed("Не удалось получить публичный ключ устройства")
        }
        var error: Unmanaged<CFError>?
        guard let pkcs1 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            let message = error?.takeRetainedValue().localizedDescription ?? "Не удалось экспортировать публичный ключ"
            throw DeviceKeyError.operationFailed(message)
        }
        return RSASPkiCodec.wrapPKCS1PublicKey(pkcs1).base64EncodedString()
    }

    func decryptWrappedKey(_ wrappedKeyBase64: String, deviceID: String) throws -> Data {
        guard let privateKey = try privateKey(deviceID: deviceID) else {
            throw DeviceKeyError.keyNotFound
        }
        guard let ciphertext = Data(base64Encoded: wrappedKeyBase64),
              ciphertext.count == SecKeyGetBlockSize(privateKey) else {
            throw DeviceKeyError.operationFailed("Некорректный wrapped key")
        }
        guard SecKeyIsAlgorithmSupported(privateKey, .decrypt, .rsaEncryptionOAEPSHA256) else {
            throw DeviceKeyError.operationFailed("RSA-OAEP-SHA-256 не поддерживается для расшифровки")
        }
        var error: Unmanaged<CFError>?
        guard let plaintext = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionOAEPSHA256, ciphertext as CFData, &error) as Data? else {
            let message = error?.takeRetainedValue().localizedDescription ?? "Не удалось расшифровать ключ сообщения"
            throw DeviceKeyError.operationFailed(message)
        }
        return plaintext
    }

    func encryptKey(_ key: Data, publicKeySPKIBase64: String) throws -> Data {
        guard let spki = Data(base64Encoded: publicKeySPKIBase64) else {
            throw DeviceKeyError.keyImportFailed("Некорректный публичный ключ")
        }
        let pkcs1 = try RSASPkiCodec.unwrapPKCS1PublicKey(spki)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, &error) else {
            let message = error?.takeRetainedValue().localizedDescription ?? "Не удалось импортировать публичный ключ"
            throw DeviceKeyError.keyImportFailed(message)
        }
        guard SecKeyIsAlgorithmSupported(publicKey, .encrypt, .rsaEncryptionOAEPSHA256) else {
            throw DeviceKeyError.operationFailed("RSA-OAEP-SHA-256 не поддерживается для шифрования")
        }
        guard let encrypted = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionOAEPSHA256, key as CFData, &error) as Data? else {
            let message = error?.takeRetainedValue().localizedDescription ?? "Не удалось обернуть ключ сообщения"
            throw DeviceKeyError.operationFailed(message)
        }
        return encrypted
    }

    func deletePrivateKey(deviceID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: applicationTag(deviceID: deviceID),
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    func exportPrivateKeyPKCS8(deviceID: String) throws -> Data {
        guard let key = try privateKey(deviceID: deviceID) else { throw DeviceKeyError.keyNotFound }
        var error: Unmanaged<CFError>?
        guard let pkcs1 = SecKeyCopyExternalRepresentation(key, &error) as Data? else {
            throw DeviceKeyError.operationFailed("Закрытый ключ этого устройства не экспортируется для резервной копии.")
        }
        return RSAPKCS8Codec.wrap(pkcs1)
    }

    func importTemporaryPKCS8(_ pkcs8: Data, expectedFingerprint: String) throws -> SecKey {
        let pkcs1 = try RSAPKCS8Codec.unwrap(pkcs8)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              [256, 384].contains(SecKeyGetBlockSize(privateKey)),
              let publicPKCS1 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw MessageCryptoError.invalidKey
        }
        let spki = RSASPkiCodec.wrapPKCS1PublicKey(publicPKCS1)
        try RSASPkiCodec.validatePublicKey(spki)
        guard try Self.fingerprint(spki.base64EncodedString()) == expectedFingerprint else {
            throw MessageCryptoError.invalidKey
        }
        return privateKey
    }

    static func unwrapTemporaryKey(_ base64: String, with key: SecKey) throws -> Data {
        guard let bytes = Data(base64Encoded: base64), bytes.count == SecKeyGetBlockSize(key) else {
            throw MessageCryptoError.invalidKey
        }
        var error: Unmanaged<CFError>?
        guard let result = SecKeyCreateDecryptedData(key, .rsaEncryptionOAEPSHA256, bytes as CFData, &error) as Data?,
              result.count == 32 else { throw MessageCryptoError.invalidKey }
        return result
    }

    private func generateKeyPair(deviceID: String) throws {
        let privateAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: applicationTag(deviceID: deviceID),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrIsExtractable as String: true
        ]
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: privateAttributes
        ]
        var error: Unmanaged<CFError>?
        guard SecKeyCreateRandomKey(attributes as CFDictionary, &error) != nil else {
            let message = error?.takeRetainedValue().localizedDescription ?? "Не удалось создать ключ устройства"
            throw DeviceKeyError.keyGenerationFailed(message)
        }
    }

    private func privateKey(deviceID: String) throws -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: applicationTag(deviceID: deviceID),
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DeviceKeyError.operationFailed("Keychain error \(status)")
        }
        guard let item else { return nil }
        guard CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw DeviceKeyError.operationFailed("Keychain returned an unexpected key item")
        }
        return unsafeBitCast(item, to: SecKey.self)
    }

    private func applicationTag(deviceID: String) -> Data {
        Data((keyPrefix + deviceID).utf8)
    }
}
