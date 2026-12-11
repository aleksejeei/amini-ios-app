import Foundation

enum MessageStatus: String, Codable, Hashable, Sendable {
    case sending
    case sent
    case delivered
    case read
    case failed
    case received
    case unavailable
}

enum MessageType: String, Codable, Hashable, Sendable {
    case text
    case file
    case unknown
}

struct Message: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var chatID: String
    var senderID: String
    var clientMessageID: String
    var seq: Int64?
    var type: MessageType
    var text: String?
    var createdAt: Date
    var available: Bool
    var status: MessageStatus
    var isOutgoing: Bool
    var recipientID: String?
    var errorMessage: String?

    var displayText: String {
        if let text, !text.isEmpty { return text }
        if !available { return "Сообщение недоступно на этом устройстве" }
        if let errorMessage { return errorMessage }
        if type == .file { return "Файлы пока не поддерживаются в iOS-приложении" }
        return "Не удалось расшифровать сообщение"
    }
}
