import Foundation
import CryptoKit

enum FileCrypto {
    static func seal(_ bytes: Data, context: MessageContext) throws -> (blob: Data, key: Data, iv: Data) {
        let key = SymmetricKey(size: .bits256)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(bytes, using: key, nonce: nonce, authenticating: aad(context))
        var blob = sealed.ciphertext
        blob.append(sealed.tag)
        return (blob, key.withUnsafeBytes { Data($0) }, nonce.withUnsafeBytes { Data($0) })
    }

    static func open(_ blob: Data, keyBase64: String, ivBase64: String,
                     expectedSize: Int, context: MessageContext) throws -> Data {
        guard let key = Data(base64Encoded: keyBase64), key.count == 32,
              let iv = Data(base64Encoded: ivBase64), iv.count == 12,
              blob.count >= 16 else { throw MessageCryptoError.invalidCiphertext }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv),
                                        ciphertext: Data(blob.dropLast(16)), tag: Data(blob.suffix(16)))
        let bytes = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad(context))
        guard bytes.count == expectedSize else { throw MessageCryptoError.invalidCiphertext }
        return bytes
    }

    private static func aad(_ context: MessageContext) -> Data {
        var result = Data("file:".utf8)
        result.append(context.aad)
        return result
    }
}
