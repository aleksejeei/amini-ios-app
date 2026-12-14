import Foundation
import CryptoKit
import CommonCrypto
import Security

enum KeyBackupCrypto {
    static func seal(_ plaintext: Data, password: String, userID: String,
                     sourceDeviceID: String) throws -> String {
        let salt = try randomBytes(16)
        let iv = try randomBytes(12)
        return try seal(plaintext, password: password, userID: userID,
                        sourceDeviceID: sourceDeviceID, salt: salt, iv: iv)
    }

    static func seal(_ plaintext: Data, password: String, userID: String,
                     sourceDeviceID: String, salt: Data, iv: Data) throws -> String {
        guard salt.count == 16, iv.count == 12, !password.isEmpty else { throw MessageCryptoError.invalidKey }
        let key = try deriveKey(password: password, salt: salt)
        let box = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(data: iv),
                                   authenticating: aad(userID: userID, deviceID: sourceDeviceID))
        var data = Data([1])
        data.append(salt)
        data.append(iv)
        data.append(box.ciphertext)
        data.append(box.tag)
        guard data.count <= 65_536 else { throw AppError.unsupportedPayload }
        return data.base64EncodedString()
    }

    static func open(_ encoded: String, password: String, userID: String,
                     sourceDeviceID: String) throws -> Data {
        guard let data = Data(base64Encoded: encoded), data.count >= 46,
              data.count <= 65_536, data[0] == 1 else { throw MessageCryptoError.invalidCiphertext }
        let salt = Data(data[1..<17])
        let iv = Data(data[17..<29])
        let key = try deriveKey(password: password, salt: salt)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv),
                                        ciphertext: Data(data[29..<(data.count - 16)]),
                                        tag: Data(data.suffix(16)))
        return try AES.GCM.open(box, using: key, authenticating: aad(userID: userID, deviceID: sourceDeviceID))
    }

    private static func aad(userID: String, deviceID: String) -> Data {
        Data("amini-key-backup-1:\(userID.lowercased()):\(deviceID.lowercased())".utf8)
    }

    private static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        let passwordBytes = Data(password.precomposedStringWithCanonicalMapping.utf8)
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = passwordBytes.withUnsafeBytes { passwordBuffer in
            salt.withUnsafeBytes { saltBuffer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBuffer.baseAddress?.assumingMemoryBound(to: Int8.self),
                    passwordBytes.count,
                    saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    600_000,
                    &bytes,
                    bytes.count
                )
            }
        }
        guard result == kCCSuccess else { throw MessageCryptoError.invalidKey }
        return SymmetricKey(data: Data(bytes))
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var result = Data(count: count)
        let status = result.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else { throw MessageCryptoError.invalidKey }
        return result
    }
}
