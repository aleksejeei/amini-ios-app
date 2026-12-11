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
        status: MessageStatus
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
            errorMessage: nil
        )
    }
}
