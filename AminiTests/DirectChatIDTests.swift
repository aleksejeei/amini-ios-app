import Foundation
import XCTest
@testable import Amini

final class DirectChatIDTests: XCTestCase {
    func testDirectChatIDIsDeterministicAndOrderIndependent() {
        let first = "11111111-1111-1111-1111-111111111111"
        let second = "22222222-2222-2222-2222-222222222222"
        let expected = "7c1b1e1c699b9760449f40988d84e64f01ff11ce95d8d30f06f7bf29b7b88740"

        XCTAssertEqual(DirectChatID.make(firstUserID: first, secondUserID: second), expected)
        XCTAssertEqual(DirectChatID.make(firstUserID: second, secondUserID: first), expected)
    }
}
