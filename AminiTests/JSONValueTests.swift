import XCTest
@testable import Amini

final class JSONValueTests: XCTestCase {
    func testObjectRoundTrip() throws {
        let value = JSONValue.object([
            "type": .string("message"),
            "seq": .number(42),
            "ok": .bool(true)
        ])
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(decoded["type"]?.stringValue, "message")
    }
}
