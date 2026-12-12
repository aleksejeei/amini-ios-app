import Foundation
import XCTest
@testable import Amini

final class JSONValueTests: XCTestCase {
    func testObjectRoundTrip() throws {
        let value = JSONValue.object([
            "type": .string("message"),
            "seq": .integer(42),
            "ok": .bool(true)
        ])
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(decoded["type"]?.stringValue, "message")
    }

    func testLargeIntegerSurvivesSyncPayloadRoundTrip() throws {
        let data = Data(#"{"seq":9007199254740993}"#.utf8)
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(try value.decode(LargeSequence.self).seq, 9_007_199_254_740_993)
        let fromSocket = JSONValue.fromJSONObject(try JSONSerialization.jsonObject(with: data))
        XCTAssertEqual(try fromSocket.decode(LargeSequence.self).seq, 9_007_199_254_740_993)
    }

    private struct LargeSequence: Decodable {
        let seq: Int64
    }
}
