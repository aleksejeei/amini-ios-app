import XCTest
@testable import Amini

final class GroupSenderDisplayTests: XCTestCase {
    func testIncomingGroupMessageShowsUsername() {
        let message = makeMessage(isOutgoing: false, senderID: "56E75F67-18B4-43A9-AFD7-8799B331E259")

        let name = GroupSenderDisplay.name(
            for: message,
            chatKind: .group,
            senderNames: ["56e75f67-18b4-43a9-afd7-8799b331e259": "alex"],
            senderNamesReady: true
        )

        XCTAssertEqual(name, "alex")
    }

    func testDirectMessageDoesNotShowSenderName() {
        let message = makeMessage(isOutgoing: false)

        let name = GroupSenderDisplay.name(
            for: message,
            chatKind: .direct,
            senderNames: [message.senderID.lowercased(): "alex"],
            senderNamesReady: true
        )

        XCTAssertNil(name)
    }

    func testOutgoingGroupMessageDoesNotShowSenderName() {
        let message = makeMessage(isOutgoing: true)

        let name = GroupSenderDisplay.name(
            for: message,
            chatKind: .group,
            senderNames: [message.senderID.lowercased(): "alex"],
            senderNamesReady: true
        )

        XCTAssertNil(name)
    }

    func testUnknownChatKindDoesNotShowSenderName() {
        let message = makeMessage(isOutgoing: false)

        let name = GroupSenderDisplay.name(
            for: message,
            chatKind: .unknown,
            senderNames: [message.senderID.lowercased(): "alex"],
            senderNamesReady: true
        )

        XCTAssertNil(name)
    }

    func testUnknownGroupSenderFallsBackToStableUserID() {
        let message = makeMessage(isOutgoing: false)

        let name = GroupSenderDisplay.name(
            for: message,
            chatKind: .group,
            senderNames: [:],
            senderNamesReady: true
        )

        XCTAssertEqual(name, message.senderID)
    }

    func testUnknownGroupSenderIsHiddenUntilDirectoryLoads() {
        let message = makeMessage(isOutgoing: false)

        let name = GroupSenderDisplay.name(
            for: message,
            chatKind: .group,
            senderNames: [:],
            senderNamesReady: false
        )

        XCTAssertNil(name)
    }

    private func makeMessage(isOutgoing: Bool,
                             senderID: String = "56e75f67-18b4-43a9-afd7-8799b331e259") -> Message {
        Message(
            id: "message-1",
            chatID: "chat-1",
            senderID: senderID,
            clientMessageID: "client-1",
            seq: 1,
            type: .text,
            text: "hello",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            available: true,
            status: isOutgoing ? .sent : .received,
            isOutgoing: isOutgoing,
            recipientID: nil,
            errorMessage: nil
        )
    }
}
