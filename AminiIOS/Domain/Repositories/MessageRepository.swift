import Foundation

enum MessageRepositoryEvent: Sendable {
    case messageUpserted(Message)
    case chatInvalidated
    case connectionChanged(Bool)
    case syncFinished
}

protocol MessageRepository: Sendable {
    func events() -> AsyncStream<MessageRepositoryEvent>
    func isConnected() async -> Bool
    func start() async
    func stop() async
    func cachedMessages(chatID: String) async -> [Message]
    func history(chatID: String?, recipientID: String?, before: String?, limit: Int) async throws -> [Message]
    func sendText(_ text: String, chatID: String?, recipientID: String?) async throws -> Message
    func retryFailed(messageID: String, chatID: String) async throws
    func markAsRead(chatID: String, upToMessageID: String) async
}
