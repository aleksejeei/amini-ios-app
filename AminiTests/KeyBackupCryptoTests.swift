import Foundation
import XCTest
@testable import Amini

final class KeyBackupCryptoTests: XCTestCase {
    func testBackendBackupWrappingVectorAndWrongPassword() throws {
        let salt = Data((0..<16).map { UInt8($0) })
        let iv = Data((16..<28).map { UInt8($0) })
        let userID = "11111111-1111-4111-8111-111111111111"
        let sourceID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let expected = "AQABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhtJj35d18JLkvlMcetDBGMUAJwT0w=="
        let encoded = try KeyBackupCrypto.seal(Data("test".utf8), password: "test-only",
                                               userID: userID, sourceDeviceID: sourceID,
                                               salt: salt, iv: iv)
        XCTAssertEqual(encoded, expected)
        XCTAssertEqual(try KeyBackupCrypto.open(encoded, password: "test-only",
                                                userID: userID, sourceDeviceID: sourceID), Data("test".utf8))
        XCTAssertThrowsError(try KeyBackupCrypto.open(encoded, password: "incorrect",
                                                      userID: userID, sourceDeviceID: sourceID))
    }
}
