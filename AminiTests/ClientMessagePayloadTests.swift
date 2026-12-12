import Foundation
import XCTest
@testable import Amini

final class ClientMessagePayloadTests: XCTestCase {
    func testTextPayloadRoundTrip() throws {
        let payload = ClientMessagePayload.text("Привет")
        let encoded = try payload.encoded()
        XCTAssertEqual(ClientMessagePayload.decode(encoded), .text("Привет"))
    }

    func testUnknownPayloadIsUnsupported() {
        let data = Data("{\"v\":1,\"kind\":\"file\"}".utf8)
        XCTAssertEqual(ClientMessagePayload.decode(data), .unsupported)
    }
}
