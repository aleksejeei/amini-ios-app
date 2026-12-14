import Foundation
import XCTest
@testable import Amini

final class KeychainStoreTests: XCTestCase {
    func testDurableWriteOverwritesAndVerifiesExactBytes() throws {
        let keychain = KeychainStore(service: "amini-keychain-tests-\(UUID().uuidString)")
        let key = "durable-key"
        defer { keychain.removeValue(forKey: key) }
        let first = Data("first-secret".utf8)
        let second = Data("second-secret".utf8)

        try keychain.setDataDurably(first, forKey: key)
        XCTAssertEqual(try keychain.readData(forKey: key), first)
        try keychain.setDataDurably(second, forKey: key)
        XCTAssertEqual(try keychain.readData(forKey: key), second)
    }

    func testPinRefusesConflictingPreexistingValue() throws {
        let keychain = KeychainStore(service: "amini-keychain-tests-\(UUID().uuidString)")
        let key = "pinned-key"
        defer { keychain.removeValue(forKey: key) }
        let first = Data("first".utf8)
        let second = Data("second".utf8)

        try keychain.pin(first, forKey: key)
        XCTAssertThrowsError(try keychain.pin(second, forKey: key))
        XCTAssertEqual(try keychain.readData(forKey: key), first)
    }
}
