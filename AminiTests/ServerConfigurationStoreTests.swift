import XCTest
@testable import Amini

final class ServerConfigurationStoreTests: XCTestCase {
    func testHTTPSAndLocalHTTPAreValid() {
        XCTAssertTrue(ServerConfigurationStore.isValid(URL(string: "https://chat.example.com")!))
        XCTAssertTrue(ServerConfigurationStore.isValid(URL(string: "http://127.0.0.1:8000")!))
        XCTAssertTrue(ServerConfigurationStore.isValid(URL(string: "http://192.168.1.20:8000")!))
    }

    func testPrivateIPv6HTTPURLsAreAccepted() {
        XCTAssertTrue(ServerConfigurationStore.isValid(URL(string: "http://[fd00::1]:8000")!))
        XCTAssertTrue(ServerConfigurationStore.isValid(URL(string: "http://[fe80::1]:8000")!))
    }

    func testPublicHTTPIsRejected() {
        XCTAssertFalse(ServerConfigurationStore.isValid(URL(string: "http://chat.example.com")!))
        XCTAssertFalse(ServerConfigurationStore.isValid(URL(string: "ftp://chat.example.com")!))
        XCTAssertFalse(ServerConfigurationStore.isValid(URL(string: "https://user:secret@chat.example.com")!))
        XCTAssertFalse(ServerConfigurationStore.isValid(URL(string: "https://chat.example.com?token=secret")!))
    }

    func testWebSocketURLPreservesBasePath() {
        let url = ServerConfigurationStore.webSocketURL(for: URL(string: "https://chat.example.com/backend")!)
        XCTAssertEqual(url?.absoluteString, "wss://chat.example.com/backend/ws")
    }
}
