import Foundation
import Security
import XCTest
@testable import Amini

final class RSAPKCS8CodecTests: XCTestCase {
    func testPrivateKeyWrapAndTemporaryImportPreserveFingerprint() throws {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var error: Unmanaged<CFError>?
        let key = try XCTUnwrap(SecKeyCreateRandomKey(attributes as CFDictionary, &error))
        let pkcs1 = try XCTUnwrap(SecKeyCopyExternalRepresentation(key, &error) as Data?)
        let wrapped = RSAPKCS8Codec.wrap(pkcs1)
        XCTAssertEqual(try RSAPKCS8Codec.unwrap(wrapped), pkcs1)

        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        let publicPKCS1 = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, &error) as Data?)
        let fingerprint = try DeviceKeyManager.fingerprint(
            RSASPkiCodec.wrapPKCS1PublicKey(publicPKCS1).base64EncodedString()
        )
        XCTAssertNoThrow(try DeviceKeyManager().importTemporaryPKCS8(wrapped, expectedFingerprint: fingerprint))
        XCTAssertThrowsError(try DeviceKeyManager().importTemporaryPKCS8(wrapped, expectedFingerprint: "invalid"))
    }
}
