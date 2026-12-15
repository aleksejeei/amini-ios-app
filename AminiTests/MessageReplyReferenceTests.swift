import Foundation
import XCTest
@testable import Amini

final class MessageReplyReferenceTests: XCTestCase {
    func testReplyReferenceCannotUseOptimisticLocalMessageID() {
        let message = makeMessage(id: "local-4cb12fe3-a77b-4522-a588-2ccb49581f06")
        XCTAssertNil(MessageReplyReference.make(replyingTo: message))
    }

    func testReplyReferenceCanonicalizesServerAndSenderIDs() throws {
        let message = makeMessage(id: "EEEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEE0")
        let reference = try XCTUnwrap(MessageReplyReference.make(replyingTo: message))
        XCTAssertEqual(reference.messageID, "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0")
        XCTAssertEqual(reference.senderID, "11111111-1111-4111-8111-111111111111")
        XCTAssertEqual(reference.kind, .text)
        XCTAssertEqual(reference.preview, "Исходный текст")
    }

    func testReplyReferenceUsesOnlyMainContentOfAReplyChain() throws {
        var message = makeMessage(id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0")
        message.replyTo = MessageReplyReference(
            messageID: "33333333-3333-4333-8333-333333333333",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: .text,
            preview: "Не копировать"
        )
        let reference = try XCTUnwrap(MessageReplyReference.make(replyingTo: message))
        XCTAssertEqual(reference.preview, "Исходный текст")
        XCTAssertNotEqual(reference.preview, "Не копировать")
    }

    func testEmptyTextReplyReferenceOmitsPreview() throws {
        let message = makeMessage(id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0", text: "")
        let reference = try XCTUnwrap(MessageReplyReference.make(replyingTo: message))
        XCTAssertEqual(reference.kind, .text)
        XCTAssertNil(reference.preview)
    }

    func testFileReplyReferenceUsesDisplayableFileName() throws {
        let attachment = FileAttachment(
            fileID: "22222222-2222-4222-8222-222222222222",
            name: "document.pdf",
            mime: "application/pdf",
            size: 12,
            fileKeyBase64: Data(repeating: 1, count: 32).base64EncodedString(),
            fileIVBase64: Data(repeating: 2, count: 12).base64EncodedString()
        )
        let message = makeMessage(id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0", type: .file, text: nil, attachment: attachment)
        let reference = try XCTUnwrap(MessageReplyReference.make(replyingTo: message))
        XCTAssertEqual(reference.kind, .file)
        XCTAssertEqual(reference.preview, "document.pdf")
    }

    private func makeMessage(
        id: String,
        type: MessageType = .text,
        text: String? = "Исходный текст",
        attachment: FileAttachment? = nil
    ) -> Message {
        Message(
            id: id,
            chatID: "chat",
            senderID: "11111111-1111-4111-8111-111111111111",
            clientMessageID: "4cb12fe3-a77b-4522-a588-2ccb49581f06",
            seq: 10,
            type: type,
            text: text,
            createdAt: Date(),
            available: true,
            status: .sent,
            isOutgoing: false,
            recipientID: nil,
            errorMessage: nil,
            attachment: attachment,
            senderDeviceID: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        )
    }
}
