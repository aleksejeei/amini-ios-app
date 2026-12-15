import Foundation
import XCTest
@testable import Amini

final class ClientMessagePayloadTests: XCTestCase {
    func testTextPayloadRoundTrip() throws {
        let payload = ClientMessagePayload.text("Привет")
        let encoded = try payload.encoded()
        XCTAssertEqual(ClientMessagePayload.decode(encoded), .text("Привет"))
    }

    func testTextReplyPayloadRoundTrip() throws {
        let reply = try XCTUnwrap(ClientMessageReplyMetadata.make(
            messageID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: "text",
            preview: "Исходный фрагмент"
        ))
        let encoded = try ClientMessagePayload.text("Согласен", replyTo: reply).encoded()
        let decoded = ClientMessagePayload.decodeDetailed(encoded)

        XCTAssertEqual(decoded.content, .text("Согласен"))
        XCTAssertEqual(decoded.replyTo, reply)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNotNil(object["reply_to"])
    }

    func testFileReplyPayloadRoundTrip() throws {
        let reply = try XCTUnwrap(ClientMessageReplyMetadata.make(
            messageID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: "file",
            preview: "document.pdf"
        ))
        let file = ClientFileDescription(
            fileID: "22222222-2222-4222-8222-222222222222",
            name: "document.pdf",
            mime: "application/pdf",
            size: 12,
            keyBase64: Data(repeating: 1, count: 32).base64EncodedString(),
            ivBase64: Data(repeating: 2, count: 12).base64EncodedString()
        )
        let encoded = try ClientMessagePayload.file(file, replyTo: reply).encoded()
        let decoded = ClientMessagePayload.decodeDetailed(encoded, type: "file")

        XCTAssertEqual(decoded.content, .file(file))
        XCTAssertEqual(decoded.replyTo, reply)
    }

    func testMissingReplyFieldIsOmittedFromEncodedPayload() throws {
        let encoded = try ClientMessagePayload.text("Привет").encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["reply_to"])
    }

    func testUnknownNestedReplyFieldsAreIgnored() {
        let sample = "{\"v\":1,\"kind\":\"text\",\"text\":\"Основной текст\",\"reply_to\":{\"message_id\":\"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0\",\"sender_id\":\"11111111-1111-4111-8111-111111111111\",\"kind\":\"text\",\"preview\":\"Фрагмент\",\"future_field\":42}}"
        let decoded = ClientMessagePayload.decodeDetailed(Data(sample.utf8))
        XCTAssertEqual(decoded.content, .text("Основной текст"))
        XCTAssertEqual(decoded.replyTo?.preview, "Фрагмент")
    }

    func testInvalidOptionalReplyPreviewIsTreatedAsAbsent() {
        let sample = "{\"v\":1,\"kind\":\"text\",\"text\":\"Основной текст\",\"reply_to\":{\"message_id\":\"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0\",\"sender_id\":\"11111111-1111-4111-8111-111111111111\",\"kind\":\"text\",\"preview\":42}}"
        let decoded = ClientMessagePayload.decodeDetailed(Data(sample.utf8))
        XCTAssertEqual(decoded.content, .text("Основной текст"))
        XCTAssertEqual(decoded.replyTo?.message_id, "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0")
        XCTAssertNil(decoded.replyTo?.preview)
    }

    func testMalformedReplyIsIgnoredWithoutBreakingMainMessage() {
        let samples = [
            "{\"v\":1,\"kind\":\"text\",\"text\":\"Основной текст\",\"reply_to\":\"broken\"}",
            "{\"v\":1,\"kind\":\"text\",\"text\":\"Основной текст\",\"reply_to\":{\"message_id\":\"bad\",\"sender_id\":\"11111111-1111-4111-8111-111111111111\",\"kind\":\"text\"}}",
            "{\"v\":1,\"kind\":\"text\",\"text\":\"Основной текст\",\"reply_to\":{\"message_id\":\"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0\",\"sender_id\":\"11111111-1111-4111-8111-111111111111\",\"kind\":\"unknown\"}}"
        ]
        for sample in samples {
            let decoded = ClientMessagePayload.decodeDetailed(Data(sample.utf8))
            XCTAssertEqual(decoded.content, .text("Основной текст"))
            XCTAssertNil(decoded.replyTo)
        }
    }

    func testReplyPreviewIsLimitedToTwoHundredCodePoints() throws {
        let longPreview = String(repeating: "a", count: 205)
        let reply = try XCTUnwrap(ClientMessageReplyMetadata.make(
            messageID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: "text",
            preview: "  \(longPreview)  "
        ))
        XCTAssertEqual(reply.preview?.unicodeScalars.count, 200)
    }

    func testReplyPreviewPreservesWhitespaceAndUnicode() throws {
        let preview = "  строка\nс переносом 👋  "
        let reply = try XCTUnwrap(ClientMessageReplyMetadata.make(
            messageID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: "text",
            preview: preview
        ))
        XCTAssertEqual(reply.preview, preview)
    }

    func testEmptyReplyPreviewIsTreatedAsAbsent() throws {
        let reply = try XCTUnwrap(ClientMessageReplyMetadata.make(
            messageID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: "text",
            preview: "   \n\t  "
        ))
        XCTAssertNil(reply.preview)
    }

    func testUnknownPayloadIsUnsupported() {
        let data = Data("{\"v\":1,\"kind\":\"file\"}".utf8)
        XCTAssertEqual(ClientMessagePayload.decode(data), .unsupported)
    }
}
