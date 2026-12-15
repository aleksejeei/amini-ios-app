import Foundation
import XCTest
@testable import Amini

final class LocalMessageStoreTests: XCTestCase {
    func testServerEchoMergesWithPendingMessageByClientMessageID() async throws {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        let clientMessageID = "4cb12fe3-a77b-4522-a588-2ccb49581f06"

        let local = makeMessage(
            id: "local-\(clientMessageID)",
            clientMessageID: clientMessageID,
            text: "Привет",
            status: .sending
        )
        await store.upsert(local)

        let serverEcho = makeMessage(
            id: "5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11",
            clientMessageID: clientMessageID,
            text: nil,
            status: .sent
        )
        await store.upsert(serverEcho)

        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].id, serverEcho.id)
        XCTAssertEqual(messages[0].status, .sent)
        XCTAssertEqual(messages[0].text, "Привет")
    }

    func testLegacyUppercaseClientMessageIDsAreCanonicalizedAndDeduplicated() async throws {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        let uppercaseID = "4CB12FE3-A77B-4522-A588-2CCB49581F06"
        let lowercaseID = uppercaseID.lowercased()

        let legacyLocal = makeMessage(
            id: "local-\(uppercaseID)",
            clientMessageID: uppercaseID,
            text: "Локальный текст",
            status: .sending
        )
        let serverMessage = makeMessage(
            id: "5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11",
            clientMessageID: lowercaseID,
            text: nil,
            status: .sent
        )
        let data = try JSONEncoder.amini.encode([legacyLocal, serverMessage])
        try data.write(to: directory.appendingPathComponent("chat.json"))

        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].id, serverMessage.id)
        XCTAssertEqual(messages[0].clientMessageID, lowercaseID)
        XCTAssertEqual(messages[0].status, .sent)
        XCTAssertEqual(messages[0].text, "Локальный текст")
        let migratedRawData = try Data(contentsOf: directory.appendingPathComponent("chat.json"))
        XCTAssertTrue(LocalCacheCrypto.isEncrypted(migratedRawData))
    }

    func testPersistedMessageCacheIsEncryptedAtRest() async throws {
        let directory = makeTemporaryDirectory()
        let crypto = LocalCacheCrypto(
            keychain: KeychainStore(service: "amini-message-cache-tests-\(UUID().uuidString)"),
            keyIdentifier: "cache-key"
        )
        let store = LocalMessageStore(rootDirectory: directory, fileCrypto: crypto)
        let secretText = "Секретный текст кэша"
        await store.upsert(makeMessage(
            id: "local-message",
            clientMessageID: "4cb12fe3-a77b-4522-a588-2ccb49581f06",
            text: secretText,
            status: .sending
        ))

        let rawData = try Data(contentsOf: directory.appendingPathComponent("chat.json"))
        XCTAssertTrue(LocalCacheCrypto.isEncrypted(rawData))
        XCTAssertNil(rawData.range(of: Data(secretText.utf8)))
        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.first?.text, secretText)
    }

    func testOutgoingEchoMigratesLegacyPendingMessageAcrossChatIDs() async throws {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        let clientMessageID = "4cb12fe3-a77b-4522-a588-2ccb49581f06"

        let pending = makeMessage(
            id: "local-\(clientMessageID)",
            chatID: "legacy-chat",
            clientMessageID: clientMessageID,
            text: "Перенесённое",
            status: .sending
        )
        await store.upsert(pending)

        let echo = makeMessage(
            id: "5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11",
            chatID: "server-chat",
            clientMessageID: clientMessageID,
            text: nil,
            status: .sent
        )
        await store.upsert(echo)

        let legacyMessages = await store.messages(chatID: "legacy-chat")
        let serverMessages = await store.messages(chatID: "server-chat")
        XCTAssertTrue(legacyMessages.isEmpty)
        XCTAssertEqual(serverMessages.count, 1)
        XCTAssertEqual(serverMessages[0].id, echo.id)
        XCTAssertEqual(serverMessages[0].text, "Перенесённое")
    }

    func testSendingStatusDoesNotDowngradeConfirmedMessage() async throws {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        let clientMessageID = "4cb12fe3-a77b-4522-a588-2ccb49581f06"

        let confirmed = makeMessage(
            id: "server-message",
            clientMessageID: clientMessageID,
            text: "Уже отправлено",
            status: .sent
        )
        await store.upsert(confirmed)

        var staleRetry = confirmed
        staleRetry.status = .sending
        await store.upsert(staleRetry)

        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].status, .sent)
    }

    func testServerEchoPreservesReplyReferenceFromPendingMessage() async throws {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        let clientMessageID = "4cb12fe3-a77b-4522-a588-2ccb49581f06"
        let reply = MessageReplyReference(
            messageID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
            senderID: "11111111-1111-4111-8111-111111111111",
            kind: .text,
            preview: "Исходный фрагмент"
        )
        let local = makeMessage(
            id: "local-\(clientMessageID)",
            clientMessageID: clientMessageID,
            text: "Ответ",
            status: .sending,
            replyTo: reply
        )
        await store.upsert(local)
        let serverEcho = makeMessage(
            id: "5c2cc9ca-b5cc-47c2-b522-e507cd7a5e11",
            clientMessageID: clientMessageID,
            text: nil,
            status: .sent
        )
        await store.upsert(serverEcho)

        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].replyTo, reply)
    }

    func testMessageInitializerPreservesAttachmentAndSenderDevice() {
        let attachment = FileAttachment(fileID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0",
                                        name: "note.txt", mime: "text/plain", size: 4,
                                        fileKeyBase64: Data(repeating: 1, count: 32).base64EncodedString(),
                                        fileIVBase64: Data(repeating: 2, count: 12).base64EncodedString())
        let message = Message(id: "message", chatID: "chat", senderID: "sender",
                              clientMessageID: "4cb12fe3-a77b-4522-a588-2ccb49581f06",
                              seq: nil, type: .file, text: nil, createdAt: Date(),
                              available: true, status: .sent, isOutgoing: false,
                              recipientID: nil, errorMessage: nil,
                              attachment: attachment, senderDeviceID: "device")
        XCTAssertEqual(message.attachment, attachment)
        XCTAssertEqual(message.senderDeviceID, "device")
    }

    func testSameClientMessageIDFromDifferentSenderDoesNotMerge() async {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        let clientMessageID = "4cb12fe3-a77b-4522-a588-2ccb49581f06"
        let outgoing = makeMessage(id: "local-\(clientMessageID)", clientMessageID: clientMessageID,
                                   text: "Исходящее", status: .sending)
        await store.upsert(outgoing)

        var foreign = makeMessage(id: "server-foreign", clientMessageID: clientMessageID,
                                  text: "Чужое", status: .received)
        foreign.senderID = "other-user"
        foreign.isOutgoing = false
        foreign.senderDeviceID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        await store.upsert(foreign)

        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(Set(messages.map(\.id)), [outgoing.id, foreign.id])
    }

    func testReadStatusPropagatesWithoutDowngradingNewerStates() async throws {
        let directory = makeTemporaryDirectory()
        let store = LocalMessageStore(rootDirectory: directory)
        var first = makeMessage(id: "first", clientMessageID: UUID().uuidString, text: "1", status: .sent)
        first.seq = 1
        var second = makeMessage(id: "second", clientMessageID: UUID().uuidString, text: "2", status: .delivered)
        second.seq = 2
        var boundary = makeMessage(id: "boundary", clientMessageID: UUID().uuidString, text: "3", status: .delivered)
        boundary.seq = 3
        var foreign = makeMessage(id: "foreign", clientMessageID: UUID().uuidString, text: "4", status: .sent)
        foreign.seq = 2
        foreign.senderID = "other-user"
        var thirdSender = makeMessage(id: "third", clientMessageID: UUID().uuidString, text: "5", status: .sent)
        thirdSender.seq = 2
        thirdSender.senderID = "third-user"
        for message in [first, second, boundary, foreign, thirdSender] {
            await store.upsert(message)
        }

        let result = try await store.applyStatusDurably(chatID: "chat", boundaryMessageID: "boundary", status: .read, byUserID: "other-user")
        XCTAssertEqual(result?.changed, true)
        let messages = await store.messages(chatID: "chat")
        XCTAssertEqual(messages.first(where: { $0.id == "first" })?.status, .read)
        XCTAssertEqual(messages.first(where: { $0.id == "second" })?.status, .read)
        XCTAssertEqual(messages.first(where: { $0.id == "boundary" })?.status, .read)
        XCTAssertEqual(messages.first(where: { $0.id == "foreign" })?.status, .sent)
        XCTAssertEqual(messages.first(where: { $0.id == "third" })?.status, .read)

        let stale = try await store.applyStatusDurably(chatID: "chat", boundaryMessageID: "first", status: .delivered, byUserID: "other-user")
        XCTAssertEqual(stale?.changed, false)
        let afterStale = await store.messages(chatID: "chat")
        XCTAssertEqual(afterStale.first(where: { $0.id == "first" })?.status, .read)
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("amini-message-store-tests")
            .appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeMessage(
        id: String,
        chatID: String = "chat",
        clientMessageID: String,
        text: String?,
        status: MessageStatus,
        replyTo: MessageReplyReference? = nil
    ) -> Message {
        Message(
            id: id,
            chatID: chatID,
            senderID: "current-user",
            clientMessageID: clientMessageID,
            seq: nil,
            type: .text,
            text: text,
            createdAt: Date(),
            available: true,
            status: status,
            isOutgoing: true,
            recipientID: "peer",
            errorMessage: nil,
            replyTo: replyTo
        )
    }
}
