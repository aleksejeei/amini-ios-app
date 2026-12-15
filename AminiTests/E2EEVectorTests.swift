import CryptoKit
import Foundation
import XCTest
@testable import Amini

private struct E2EEVectors: Decodable {
    struct Vector: Decodable {
        struct File: Decodable {
            let plaintext_base64: String
            let blob_base64: String
        }
        struct Message: Decodable {
            let id: String
            let sender_id: String
            let chat_id: String
            let client_msg_id: String
            let sender_device_id: String
            let type: String
            let data: String
            let iv: String
        }
        let name: String
        let plaintext_utf8: String
        let aad_utf8: String
        let aes_key_base64: String
        let file: File?
        let message: Message
    }
    struct Recipient: Decodable {
        let user_id: String
        let pubkey: String
        let fingerprint: String
    }
    let recipient: Recipient
    let vectors: [Vector]
}

final class E2EEVectorTests: XCTestCase {
    private func loadFixture() throws -> E2EEVectors {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
#else
        let bundle = Bundle(for: E2EEVectorTests.self)
#endif
        let url = try XCTUnwrap(bundle.url(forResource: "e2ee-vectors", withExtension: "json"))
        let fixture = try JSONDecoder().decode(E2EEVectors.self, from: try Data(contentsOf: url))
        XCTAssertEqual(fixture.vectors.count, 4)
        return fixture
    }

    func testVectorsPassAndTamperingIsRejected() throws {
        let fixture = try loadFixture()
        for vector in fixture.vectors {
            let context = try MessageContext(
                chatID: vector.message.chat_id,
                clientMessageID: vector.message.client_msg_id,
                senderDeviceID: vector.message.sender_device_id
            )
            XCTAssertEqual(String(decoding: context.aad, as: UTF8.self), vector.aad_utf8, vector.name)
            XCTAssertEqual(context.aad.count, DirectChatID.isDirectID(vector.message.chat_id) ? 138 : 110)

            let keyData = try XCTUnwrap(Data(base64Encoded: vector.aes_key_base64))
            XCTAssertEqual(keyData.count, 32)
            let opened = try MessageCrypto.open(dataBase64: vector.message.data, ivBase64: vector.message.iv, keyData: keyData, context: context)
            XCTAssertEqual(String(decoding: opened, as: UTF8.self), vector.plaintext_utf8, vector.name)
            let decodedPayload = ClientMessagePayload.decodeDetailed(opened, type: vector.message.type)
            if vector.name == "direct-text-reply" {
                XCTAssertEqual(decodedPayload.content, .text("Согласен"), vector.name)
                XCTAssertEqual(ClientMessagePayload.decode(opened, type: vector.message.type), .text("Согласен"), vector.name)
                let original = fixture.vectors.first { $0.name == "direct-text" }
                XCTAssertEqual(decodedPayload.replyTo?.message_id, "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0", vector.name)
                XCTAssertEqual(decodedPayload.replyTo?.message_id, original?.message.id, vector.name)
                XCTAssertEqual(decodedPayload.replyTo?.sender_id, "11111111-1111-4111-8111-111111111111", vector.name)
                XCTAssertEqual(decodedPayload.replyTo?.sender_id, original?.message.sender_id, vector.name)
                XCTAssertEqual(decodedPayload.replyTo?.kind, "text", vector.name)
                XCTAssertEqual(decodedPayload.replyTo?.preview, "Привет, Amini! 👋", vector.name)
            }
            if let file = vector.file {
                guard case .file(let descriptor) = decodedPayload.content else {
                    XCTFail("File description did not decode")
                    continue
                }
                let attachment = FileAttachment(fileID: descriptor.fileID, name: descriptor.name, mime: descriptor.mime,
                                                size: descriptor.size, fileKeyBase64: descriptor.keyBase64,
                                                fileIVBase64: descriptor.ivBase64)
                let blob = try XCTUnwrap(Data(base64Encoded: file.blob_base64))
                let expected = try XCTUnwrap(Data(base64Encoded: file.plaintext_base64))
                XCTAssertEqual(try FileCrypto.open(blob, keyBase64: attachment.fileKeyBase64,
                                                   ivBase64: attachment.fileIVBase64, expectedSize: attachment.size,
                                                   context: context), expected)
                var corrupted = blob
                corrupted[corrupted.count - 1] ^= 1
                XCTAssertThrowsError(try FileCrypto.open(corrupted, keyBase64: attachment.fileKeyBase64,
                                                         ivBase64: attachment.fileIVBase64, expectedSize: attachment.size,
                                                         context: context))
            }

            let nonce = try AES.GCM.Nonce(data: XCTUnwrap(Data(base64Encoded: vector.message.iv)))
            let sealed = try MessageCrypto.seal(opened, key: SymmetricKey(data: keyData), nonce: nonce, context: context)
            XCTAssertEqual(sealed.base64EncodedString(), vector.message.data, vector.name)

            let parts = [vector.message.chat_id, vector.message.client_msg_id, vector.message.sender_device_id]
            for index in parts.indices {
                var mutated = parts
                let id = parts[index]
                let replacement: Character = id.hasPrefix("0") ? "1" : "0"
                mutated[index] = String(replacement) + id.dropFirst()
                guard let mutatedContext = try? MessageContext(chatID: mutated[0], clientMessageID: mutated[1], senderDeviceID: mutated[2]) else { continue }
                XCTAssertThrowsError(
                    try MessageCrypto.open(dataBase64: vector.message.data, ivBase64: vector.message.iv, keyData: keyData, context: mutatedContext),
                    vector.name
                )
            }

            if var corrupted = Data(base64Encoded: vector.message.data), corrupted.count > 15 {
                corrupted[corrupted.count - 1] ^= 1
                XCTAssertThrowsError(
                    try MessageCrypto.open(dataBase64: corrupted.base64EncodedString(), ivBase64: vector.message.iv, keyData: keyData, context: context),
                    vector.name
                )
            }
        }
    }

    func testDirectChatIDAndSPKIFingerprint() throws {
        let fixture = try loadFixture()
        let direct = try XCTUnwrap(fixture.vectors.first { $0.name == "direct-text" })
        XCTAssertEqual(
            DirectChatID.make(firstUserID: direct.message.sender_id, secondUserID: fixture.recipient.user_id),
            direct.message.chat_id
        )
        XCTAssertEqual(
            DirectChatID.make(firstUserID: fixture.recipient.user_id, secondUserID: direct.message.sender_id),
            direct.message.chat_id
        )
        XCTAssertEqual(try DeviceKeyManager.fingerprint(fixture.recipient.pubkey), fixture.recipient.fingerprint)
        XCTAssertNoThrow(try RSASPkiCodec.validatePublicKey(XCTUnwrap(Data(base64Encoded: fixture.recipient.pubkey))))
    }

    func testMessageDTOUsesSenderDeviceIDFromBackendSchema() throws {
        let json = """
        {"id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0","chat_id":"90b3f6e0fe9888c051f30305c43f6b8ab04e99944980f8715cc9f6e6b7fe9503","sender_id":"11111111-1111-4111-8111-111111111111","sender_device_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","client_msg_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc0","seq":100,"type":"text","data":"aGVsbG8","iv":"oKGio6Slpqeoqaqr","key":"d3JhcHBlZA","mentions":[],"created_at":1735689600000,"available":true,"status":"sent"}
        """
        let dto = try JSONDecoder.amini.decode(MessageDTO.self, from: Data(json.utf8))
        XCTAssertEqual(dto.senderDeviceID, "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")
    }
}
