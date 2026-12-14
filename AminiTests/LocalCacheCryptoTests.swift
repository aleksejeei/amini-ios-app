import Foundation
import XCTest
@testable import Amini

final class LocalCacheCryptoTests: XCTestCase {
    func testEncryptionRoundTripDoesNotExposePlaintext() throws {
        let crypto = makeCrypto()
        let plaintext = Data("очень приватное сообщение".utf8)
        let encrypted = try crypto.encrypt(plaintext, context: "test")

        XCTAssertTrue(LocalCacheCrypto.isEncrypted(encrypted))
        XCTAssertNotEqual(encrypted, plaintext)
        XCTAssertNil(encrypted.range(of: plaintext))
        XCTAssertEqual(try crypto.decrypt(encrypted, context: "test"), plaintext)
    }

    func testTamperedCiphertextFailsAuthentication() throws {
        let crypto = makeCrypto()
        var encrypted = try crypto.encrypt(Data("secret".utf8), context: "test")
        let lastIndex = encrypted.index(before: encrypted.endIndex)
        encrypted[lastIndex] ^= 0x01

        XCTAssertThrowsError(try crypto.decrypt(encrypted, context: "test"))
    }

    func testDifferentFileContextCannotDecrypt() throws {
        let crypto = makeCrypto()
        let encrypted = try crypto.encrypt(Data("secret".utf8), context: "first-file")

        XCTAssertThrowsError(try crypto.decrypt(encrypted, context: "second-file"))
    }

    func testDifferentKeyCannotDecrypt() throws {
        let first = makeCrypto()
        let second = makeCrypto()
        let encrypted = try first.encrypt(Data("secret".utf8), context: "test")

        XCTAssertThrowsError(try second.decrypt(encrypted, context: "test"))
    }

    private func makeCrypto() -> LocalCacheCrypto {
        let keychain = KeychainStore(service: "amini-cache-tests-\(UUID().uuidString)")
        return LocalCacheCrypto(keychain: keychain, keyIdentifier: "cache-key")
    }
}
