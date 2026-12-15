import Foundation
import CryptoKit

struct MessageContext: Sendable {
    let chatID: String
    let clientMessageID: String
    let senderDeviceID: String

    init(chatID: String, clientMessageID: String, senderDeviceID: String) throws {
        guard DirectChatID.isDirectID(chatID) || UUID(uuidString: chatID) != nil,
              UUID(uuidString: clientMessageID) != nil,
              UUID(uuidString: senderDeviceID) != nil else { throw MessageCryptoError.invalidCiphertext }
        self.chatID = chatID.lowercased()
        self.clientMessageID = clientMessageID.lowercased()
        self.senderDeviceID = senderDeviceID.lowercased()
    }

    var aad: Data {
        Data("\(chatID):\(clientMessageID):\(senderDeviceID)".utf8)
    }
}

struct DeviceEncryptionKey: Equatable, Sendable {
    let deviceID: String
    let publicKeySPKIBase64: String
    let fingerprint: String

    func validate() throws {
        guard UUID(uuidString: deviceID) != nil,
              try DeviceKeyManager.fingerprint(publicKeySPKIBase64) == fingerprint else {
            throw MessageCryptoError.invalidKey
        }
    }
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

    func verifyLocalKey(_ key: DeviceEncryptionKey) throws {
        guard try deviceKeyManager.publicKeySPKIBase64(deviceID: key.deviceID) == key.publicKeySPKIBase64 else {
            throw AppError.deviceKeyUnavailable
        }
    }

    func encryptText(_ text: String, replyTo: ClientMessageReplyMetadata? = nil,
                     context: MessageContext, deviceKeys: [DeviceEncryptionKey]) throws -> EncryptedPayload {
        let payload = try ClientMessagePayload.text(text, replyTo: replyTo).encoded()
        return try encryptPayload(payload, context: context, deviceKeys: deviceKeys)
    }

    func encryptFileDescription(_ attachment: ClientFileDescription, replyTo: ClientMessageReplyMetadata? = nil,
                                context: MessageContext, deviceKeys: [DeviceEncryptionKey]) throws -> EncryptedPayload {
        try encryptPayload(ClientMessagePayload.file(attachment, replyTo: replyTo).encoded(), context: context, deviceKeys: deviceKeys)
    }

    private func encryptPayload(_ payload: Data, context: MessageContext, deviceKeys: [DeviceEncryptionKey]) throws -> EncryptedPayload {
        guard deviceKeys.contains(where: { $0.deviceID == context.senderDeviceID }) else {
            throw MessageCryptoError.invalidKey
        }
        let symmetricKey = SymmetricKey(size: .bits256)
        let nonce = AES.GCM.Nonce()
        let ciphertextWithTag = try Self.seal(payload, key: symmetricKey, nonce: nonce, context: context)
        let keyData = symmetricKey.withUnsafeBytes { Data($0) }
        var seen = Set<String>()
        let wrapped = try deviceKeys.map { deviceKey -> WrappedDeviceKey in
            guard seen.insert(deviceKey.deviceID).inserted else { throw MessageCryptoError.invalidKey }
            try deviceKey.validate()
            let encryptedKey = try deviceKeyManager.encryptKey(keyData, publicKeySPKIBase64: deviceKey.publicKeySPKIBase64)
            return WrappedDeviceKey(deviceID: deviceKey.deviceID, wrappedKeyBase64: encryptedKey.base64EncodedString())
        }
        return EncryptedPayload(
            dataBase64: ciphertextWithTag.base64EncodedString(),
            ivBase64: nonce.withUnsafeBytes { Data($0).base64EncodedString() },
            wrappedKeys: wrapped
        )
    }

    static func seal(_ payload: Data, key: SymmetricKey, nonce: AES.GCM.Nonce, context: MessageContext) throws -> Data {
        let sealed = try AES.GCM.seal(payload, using: key, nonce: nonce, authenticating: context.aad)
        var ciphertextWithTag = Data()
        ciphertextWithTag.append(sealed.ciphertext)
        ciphertextWithTag.append(sealed.tag)
        return ciphertextWithTag
    }

    func decrypt(dataBase64: String, ivBase64: String, wrappedKeyBase64: String, deviceID: String,
                 context: MessageContext, type: String) throws -> DecodedClientMessagePayload {
        let keyData = try deviceKeyManager.decryptWrappedKey(wrappedKeyBase64, deviceID: deviceID)
        let plaintext = try Self.open(dataBase64: dataBase64, ivBase64: ivBase64, keyData: keyData, context: context)
        return ClientMessagePayload.decodeDetailed(plaintext, type: type)
    }

    static func open(dataBase64: String, ivBase64: String, keyData: Data, context: MessageContext) throws -> Data {
        guard let ciphertextWithTag = Data(base64Encoded: dataBase64),
              let nonceData = Data(base64Encoded: ivBase64),
              nonceData.count == 12,
              (17...16384).contains(ciphertextWithTag.count) else {
            throw MessageCryptoError.invalidCiphertext
        }
        guard keyData.count == 32 else { throw MessageCryptoError.invalidKey }
        let symmetricKey = SymmetricKey(data: keyData)
        let ciphertext = Data(ciphertextWithTag.dropLast(16))
        let tag = Data(ciphertextWithTag.suffix(16))

        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: symmetricKey, authenticating: context.aad)
        } catch {
            throw MessageCryptoError.decryptionFailed
        }
    }
}
