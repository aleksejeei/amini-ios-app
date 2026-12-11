import XCTest
@testable import Amini

final class BackendContractTests: XCTestCase {
    func testChatListDecodesBackendSchema() throws {
        let json = """
        {"items":[{"created_at":1797003087288,"created_by":"edd3b05a-c350-4c8b-b1a9-9ca38e629ff9","id":"2d0bc7d15ed18b750fd550ad0b27711a10a9a63ad779c2bc4cab6630d081c2c4","notifications_muted":false,"title":null,"type":"direct","unread_count":1}]}
        """
        let response = try JSONDecoder.amini.decode(ChatListResponseDTO.self, from: Data(json.utf8))
        XCTAssertEqual(response.items.count, 1)
        XCTAssertEqual(response.items[0].chatID, "2d0bc7d15ed18b750fd550ad0b27711a10a9a63ad779c2bc4cab6630d081c2c4")
        XCTAssertEqual(response.items[0].type, "direct")
        XCTAssertNil(response.items[0].title)
        XCTAssertEqual(response.items[0].createdByID, "edd3b05a-c350-4c8b-b1a9-9ca38e629ff9")
        XCTAssertEqual(response.items[0].unreadCount, 1)
    }

    func testGroupDecodesBackendSchema() throws {
        let json = """
        {"created_at":1797003169528,"created_by":"edd3b05a-c350-4c8b-b1a9-9ca38e629ff9","id":"28ae0119-4e45-4ace-856e-0a794644d5a8","members":[{"joined_at":1797003169528,"last_read_seq":0,"notifications_muted":false,"role":"member","user_id":"56e75f67-d8bb-413e-8205-5d2e2f8114ca","visible_from_seq":0},{"joined_at":1797003169528,"last_read_seq":0,"notifications_muted":false,"role":"owner","user_id":"edd3b05a-c350-4c8b-b1a9-9ca38e629ff9","visible_from_seq":0}],"title":"Team","type":"group"}
        """
        let group = try JSONDecoder.amini.decode(GroupDTO.self, from: Data(json.utf8))
        XCTAssertEqual(group.chatID, "28ae0119-4e45-4ace-856e-0a794644d5a8")
        XCTAssertEqual(group.name, "Team")
        XCTAssertEqual(Set(group.memberIDs), Set([
            "56e75f67-d8bb-413e-8205-5d2e2f8114ca",
            "edd3b05a-c350-4c8b-b1a9-9ca38e629ff9"
        ]))
    }

    func testHistoryMessageDecodesBackendSchema() throws {
        let json = """
        {"items":[{"available":true,"chat_id":"chat","client_msg_id":"4cb12fe3-a77b-4522-a588-2ccb49581f06","created_at":1797003087293,"data":"cipher","id":"5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11","iv":"v1E5gd5g2GGnBa1g","key":"wrapped","mentions":[],"sender_device_id":"72b4c961-0e5c-4d61-a364-1b9dc1df9d51","sender_id":"edd3b05a-c350-4c8b-b1a9-9ca38e629ff9","seq":3,"status":"sent","type":"text"}],"next_cursor":""}
        """
        let response = try JSONDecoder.amini.decode(HistoryResponseDTO.self, from: Data(json.utf8))
        XCTAssertEqual(response.items.count, 1)
        XCTAssertEqual(response.items[0].id, "5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11")
        XCTAssertEqual(response.items[0].seq, 3)
        XCTAssertTrue(response.items[0].available)
        XCTAssertEqual(response.items[0].key, "wrapped")
    }

    func testSyncEventDecodesBackendSchema() throws {
        let json = """
        {"events":[{"payload":{"id":"5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11","iv":"v1E5gd5g2GGnBa1g","key":"wrapped","seq":3,"data":"cipher","type":"text","chat_id":"chat","mentions":[],"sender_id":"edd3b05a-c350-4c8b-b1a9-9ca38e629ff9","created_at":1797003087293,"client_msg_id":"4cb12fe3-a77b-4522-a588-2ccb49581f06","sender_device_id":"72b4c961-0e5c-4d61-a364-1b9dc1df9d51"},"seq":4,"type":"message"}],"has_more":false,"last_seq":6}
        """
        let response = try JSONDecoder.amini.decode(SyncResponseDTO.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.count, 1)
        XCTAssertEqual(response.last_seq, 6)
        let message = try response.events[0].payload.decode(MessageDTO.self)
        XCTAssertEqual(message.id, "5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11")
        XCTAssertTrue(message.available)
    }

    func testDirectChatIDMatchesObservedBackendVector() {
        let alice = "edd3b05a-c350-4c8b-b1a9-9ca38e629ff9"
        let bob = "56e75f67-d8bb-413e-8205-5d2e2f8114ca"
        let expected = "2d0bc7d15ed18b750fd550ad0b27711a10a9a63ad779c2bc4cab6630d081c2c4"
        XCTAssertEqual(DirectChatID.make(firstUserID: alice, secondUserID: bob), expected)
        XCTAssertTrue(DirectChatID.isDirectID(expected))
        XCTAssertFalse(DirectChatID.isDirectID("28ae0119-4e45-4ace-856e-0a794644d5a8"))
    }

    func testMessageDTONormalizesUppercaseClientMessageID() throws {
        let uppercaseID = "4CB12FE3-A77B-4522-A588-2CCB49581F06"
        let json = """
        {"id":"5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11","chat_id":"chat","sender_id":"user","sender_device_id":"72b4c961-0e5c-4d61-a364-1b9dc1df9d51","client_msg_id":"\(uppercaseID)","seq":3,"type":"text","data":"cipher","iv":"iv","key":"key","mentions":[],"created_at":1797003087293,"available":true,"status":"sent"}
        """
        let message = try JSONDecoder.amini.decode(MessageDTO.self, from: Data(json.utf8))
        XCTAssertEqual(message.clientMessageID, uppercaseID.lowercased())
    }

    func testMessageSavedPayloadNormalizesUppercaseClientMessageID() throws {
        let uppercaseID = "4CB12FE3-A77B-4522-A588-2CCB49581F06"
        let json = """
        {"client_msg_id":"\(uppercaseID)","message_id":"5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11","chat_id":"chat","seq":3,"created_at":1797003087293,"status":"sent","duplicate":false}
        """
        let payload = try JSONDecoder.amini.decode(WSMessageSavedPayloadDTO.self, from: Data(json.utf8))
        XCTAssertEqual(payload.client_msg_id, uppercaseID.lowercased())
    }

}
