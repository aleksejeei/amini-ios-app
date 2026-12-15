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

struct MessageReplyReference: Codable, Hashable, Sendable {
    var messageID: String
    var senderID: String
    var kind: MessageType
    var preview: String?

    init(messageID: String, senderID: String, kind: MessageType, preview: String?) {
        self.messageID = messageID
        self.senderID = senderID
        self.kind = kind
        self.preview = preview
    }

    static func make(replyingTo message: Message) -> MessageReplyReference? {
        guard message.available,
              let messageUUID = UUID(uuidString: message.id),
              let senderUUID = UUID(uuidString: message.senderID),
              message.type == .text || message.type == .file else { return nil }
        let rawPreview: String?
        switch message.type {
        case .text:
            guard let text = message.text else { return nil }
            rawPreview = text
        case .file:
            guard let attachment = message.attachment, !attachment.name.isEmpty else { return nil }
            rawPreview = attachment.name
        case .unknown:
            return nil
        }
        return MessageReplyReference(
            messageID: messageUUID.uuidString.lowercased(),
            senderID: senderUUID.uuidString.lowercased(),
            kind: message.type,
            preview: normalizedPreview(rawPreview)
        )
    }

    static func normalizedPreview(_ rawValue: String?, limit: Int = 200) -> String? {
        guard let rawValue,
              rawValue.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil else { return nil }
        var result = ""
        var scalarCount = 0
        for character in rawValue {
            let width = character.unicodeScalars.count
            guard scalarCount + width <= limit else { break }
            result.append(character)
            scalarCount += width
        }
        return result.isEmpty ? nil : result
    }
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
    var replyTo: MessageReplyReference?

    init(id: String, chatID: String, senderID: String, clientMessageID: String, seq: Int64?,
         type: MessageType, text: String?, createdAt: Date, available: Bool, status: MessageStatus,
         isOutgoing: Bool, recipientID: String?, errorMessage: String?, attachment: FileAttachment? = nil,
         senderDeviceID: String? = nil, replyTo: MessageReplyReference? = nil) {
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
        self.replyTo = replyTo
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
