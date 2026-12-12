import Foundation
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

    func testMalformedChatListIsNotSilentlyConvertedToEmpty() {
        let data = Data(#"{"chats":[]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder.amini.decode(ChatListResponseDTO.self, from: data))
    }

    func testDevicesDecodeDocumentedSchemaAndRejectMissingItems() throws {
        let data = Data("""
        {"items":[{"device_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","user_id":"11111111-1111-4111-8111-111111111111","name":"iPhone","pubkey":"","fingerprint":"","created_at":1735689600000,"last_seen_at":1735689600000,"revoked_at":null,"current":true}]}
        """.utf8)
        let devices = try JSONDecoder.amini.decode(DevicesResponseDTO.self, from: data)
        XCTAssertEqual(devices.items.first?.deviceID, "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")
        XCTAssertTrue(devices.items.first?.current == true)
        XCTAssertThrowsError(try JSONDecoder.amini.decode(DevicesResponseDTO.self, from: Data(#"{"devices":[]}"#.utf8)))
    }

    func testAdminAndAuditUsePascalCaseRFC3339NotRegularUserSchema() throws {
        let users = Data("""
        {"items":[{"ID":"11111111-1111-4111-8111-111111111111","Username":"Alex","UsernameNormalized":"alex","Status":"active","Role":"admin","ConsentPolicyVersion":"1.0","ConsentAt":"2026-01-01T00:00:00Z","CreatedAt":"2026-01-01T00:00:00.123Z","UpdatedAt":"2026-01-01T00:00:00Z","DeletedAt":null}]}
        """.utf8)
        let result = try JSONDecoder.amini.decode(AdminListDTO<AdminUserDTO>.self, from: users)
        XCTAssertEqual(result.items.first?.Role, "admin")
        XCTAssertEqual(result.items.first?.CreatedAt, "2026-01-01T00:00:00.123Z")

        let audit = Data("""
        {"items":[{"Sequence":9007199254740993,"OccurredAt":"2026-01-01T00:00:00Z","EventType":"auth.login","ObjectType":"session","ObjectID":"id","Result":"success","RequestID":"request","Metadata":{},"EntryHash":"hash"}]}
        """.utf8)
        let page = try JSONDecoder.amini.decode(AdminListDTO<AuditEntryDTO>.self, from: audit)
        XCTAssertEqual(page.items[0].Sequence, 9_007_199_254_740_993)
    }

    func testRecoveryPageHasSeparateTargetFingerprintAndMessageSequence() throws {
        let json = Data("""
        {"source_device_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","target_device_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab","target_fingerprint":"fingerprint","items":[{"message_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0","seq":135,"chat_id":"chat","sender_device_id":"device","client_msg_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc0","type":"text","data":"cipher","iv":"iv","key":"wrapped"}],"last_seq":135,"has_more":false}
        """.utf8)
        let page = try JSONDecoder.amini.decode(RecoveryPageDTO.self, from: json)
        XCTAssertEqual(page.target_device_id, "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab")
        XCTAssertEqual(page.items[0].message_id, "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0")
        XCTAssertEqual(page.items[0].seq, 135)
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
        {"events":[{"payload":{"id":"5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11","iv":"v1E5gd5g2GGnBa1g","key":"wrapped","seq":3,"data":"cipher","type":"text","chat_id":"chat","mentions":[],"sender_id":"edd3b05a-c350-4c8b-b1a9-9ca38e629ff9","created_at":1797003087293,"client_msg_id":"4cb12fe3-a77b-4522-a588-2ccb49581f06","sender_device_id":"72b4c961-0e5c-4d61-a364-1b9dc1df9d51"},"seq":4,"type":"message"}],"has_more":false,"last_seq":4}
        """
        let response = try JSONDecoder.amini.decode(SyncResponseDTO.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.count, 1)
        XCTAssertEqual(response.last_seq, 4)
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
