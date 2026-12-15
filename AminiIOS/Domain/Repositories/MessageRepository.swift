import Foundation

struct KeyTrustChange: Hashable, Sendable {
    let chatID: String
    let userID: String
    let deviceID: String
    let currentFingerprint: String?
    let newFingerprint: String
}

enum MessageRepositoryEvent: Sendable {
    case messageUpserted(Message)
    case chatInvalidated
    case connectionChanged(Bool)
    case presenceSnapshot([String])
    case presenceChanged(userID: String, online: Bool)
    case keyTrustRequired([KeyTrustChange])
    case syncFinished
}

struct MessageHistoryPage: Sendable {
    let messages: [Message]
    let nextCursor: String?
    let conversationExists: Bool
}

struct MessageHistoryFilter: Equatable, Sendable {
    var senderID: String?
    var type: MessageType?
    var fromMilliseconds: Int64?
    var untilMilliseconds: Int64?
}

protocol MessageRepository: Sendable {
    func events() -> AsyncStream<MessageRepositoryEvent>
    func isConnected() async -> Bool
    func start() async
    func stop() async
    func cachedMessages(chatID: String) async -> [Message]
    func history(chatID: String?, recipientID: String?, before: String?, limit: Int,
                 filter: MessageHistoryFilter?) async throws -> MessageHistoryPage
    func sendText(_ text: String, chatID: String?, recipientID: String?, replyTo: MessageReplyReference?) async throws -> Message
    func sendFile(_ bytes: Data, name: String, mime: String, chatID: String, replyTo: MessageReplyReference?) async throws -> Message
    func downloadFile(_ message: Message) async throws -> URL
    func retryFailed(messageID: String, chatID: String) async throws
    func keyTrustChanges(chatID: String) async -> [KeyTrustChange]
    func approveKeyTrustChange(_ change: KeyTrustChange) async throws
    func markAsRead(chatID: String, upToMessageID: String) async
}
