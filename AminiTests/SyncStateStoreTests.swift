import Foundation
import XCTest
@testable import Amini

final class SyncStateStoreTests: XCTestCase {
    func testCursorIsScopedToServerUserAndDevice() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "amini-sync-test-\(UUID().uuidString)"))
        let store = SyncStateStore(defaults: defaults)
        try store.setLastSeq(42, server: "https://one.example", userID: "alice", deviceID: "A")
        XCTAssertEqual(store.lastSeq(server: "https://one.example", userID: "alice", deviceID: "A"), 42)
        XCTAssertEqual(store.lastSeq(server: "https://two.example", userID: "alice", deviceID: "A"), 0)
        XCTAssertEqual(store.lastSeq(server: "https://one.example", userID: "bob", deviceID: "A"), 0)
        XCTAssertEqual(store.lastSeq(server: "https://one.example", userID: "alice", deviceID: "B"), 0)
    }

    func testCursorPreservesFullInt64() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "amini-sync-test-\(UUID().uuidString)"))
        let store = SyncStateStore(defaults: defaults)
        try store.setLastSeq(9_007_199_254_740_993, server: "server", userID: "user", deviceID: "device")
        XCTAssertEqual(store.lastSeq(server: "server", userID: "user", deviceID: "device"),
                       9_007_199_254_740_993)
    }
}
