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

struct FileAttachment: Codable, Hashable, Sendable {
    let fileID: String
    let name: String
    let mime: String
    let size: Int
    let fileKeyBase64: String
    let fileIVBase64: String
}

struct Message: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var chatID: String
    var senderID: String
    var senderDeviceID: String?
    var clientMessageID: String
    var seq: Int64?
    var type: MessageType
    var text: String?
    var attachment: FileAttachment?
    var createdAt: Date
    var available: Bool
    var status: MessageStatus
    var isOutgoing: Bool
    var recipientID: String?
    var errorMessage: String?

    init(id: String, chatID: String, senderID: String, clientMessageID: String, seq: Int64?,
         type: MessageType, text: String?, createdAt: Date, available: Bool, status: MessageStatus,
         isOutgoing: Bool, recipientID: String?, errorMessage: String?, attachment: FileAttachment? = nil,
         senderDeviceID: String? = nil) {
        self.id = id
        self.chatID = chatID
        self.senderID = senderID
        self.senderDeviceID = senderDeviceID
        self.clientMessageID = clientMessageID
        self.seq = seq
        self.type = type
        self.text = text
        self.attachment = attachment
        self.createdAt = createdAt
        self.available = available
        self.status = status
        self.isOutgoing = isOutgoing
        self.recipientID = recipientID
        self.errorMessage = errorMessage
    }

    var displayText: String {
        if let text, !text.isEmpty { return text }
        if let attachment { return attachment.name }
        if !available { return "Сообщение недоступно на этом устройстве" }
        if let errorMessage { return errorMessage }
        if type == .file { return "Вложение недоступно" }
        return "Не удалось расшифровать сообщение"
    }
}
