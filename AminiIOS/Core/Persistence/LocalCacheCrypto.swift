import Foundation
import CryptoKit

enum LocalCacheCryptoError: Error, Sendable {
    case invalidKey
    case invalidCiphertext
}

final class LocalCacheCrypto: @unchecked Sendable {
    private static let version: UInt8 = 1
    private static let nonceLength = 12
    private static let tagLength = 16
    private static let authenticatedDataPrefix = "amini-local-cache-1:"

    private let keychain: KeychainStore
    private let keyIdentifier: String

    init(keychain: KeychainStore = KeychainStore(), keyIdentifier: String = "local-cache-key") {
        self.keychain = keychain
        self.keyIdentifier = keyIdentifier
    }

    static func isEncrypted(_ data: Data) -> Bool {
        data.first == version
    }

    func encrypt(_ plaintext: Data, context: String) throws -> Data {
        let key = try encryptionKey()
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(
            plaintext,
            using: key,
            nonce: nonce,
            authenticating: additionalAuthenticatedData(context: context)
        )
        var result = Data([Self.version])
        result.append(nonce.withUnsafeBytes { Data($0) })
        result.append(sealed.ciphertext)
        result.append(sealed.tag)
        return result
    }

    func decrypt(_ encrypted: Data, context: String) throws -> Data {
        guard encrypted.count > 1 + Self.nonceLength + Self.tagLength,
              encrypted.first == Self.version else {
            throw LocalCacheCryptoError.invalidCiphertext
        }
        let nonceStart = encrypted.index(after: encrypted.startIndex)
        let nonceEnd = encrypted.index(nonceStart, offsetBy: Self.nonceLength)
        let tagStart = encrypted.index(encrypted.endIndex, offsetBy: -Self.tagLength)
        let nonceData = Data(encrypted[nonceStart..<nonceEnd])
        let ciphertext = Data(encrypted[nonceEnd..<tagStart])
        let tag = Data(encrypted[tagStart..<encrypted.endIndex])
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        return try AES.GCM.open(
            box,
            using: encryptionKey(),
            authenticating: additionalAuthenticatedData(context: context)
        )
    }

    private func additionalAuthenticatedData(context: String) -> Data {
        Data((Self.authenticatedDataPrefix + context).utf8)
    }

    private func encryptionKey() throws -> SymmetricKey {
        if let existing = try keychain.readData(forKey: keyIdentifier) {
            if existing.count == 32 {
                return SymmetricKey(data: existing)
            }
            keychain.removeValue(forKey: keyIdentifier)
        }

        let key = SymmetricKey(size: .bits256)
        let rawKey = key.withUnsafeBytes { Data($0) }
        do {
            try keychain.setDataDurably(rawKey, forKey: keyIdentifier)
        } catch {
            guard let existing = try keychain.readData(forKey: keyIdentifier), existing.count == 32 else {
                throw error
            }
            return SymmetricKey(data: existing)
        }
        return key
    }
}
