import Foundation

enum MessageContent: Equatable, Sendable {
    case text(String)
    case file(ClientFileDescription)
    case unsupported
}

struct ClientFileDescription: Equatable, Sendable {
    let fileID: String
    let name: String
    let mime: String
    let size: Int
    let keyBase64: String
    let ivBase64: String
}

struct ClientMessageReplyMetadata: Codable, Equatable, Sendable {
    let message_id: String
    let sender_id: String
    let kind: String
    let preview: String?

    enum CodingKeys: String, CodingKey {
        case message_id
        case sender_id
        case kind
        case preview
    }

    init(message_id: String, sender_id: String, kind: String, preview: String?) {
        self.message_id = message_id
        self.sender_id = sender_id
        self.kind = kind
        self.preview = preview
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message_id = try container.decode(String.self, forKey: .message_id)
        sender_id = try container.decode(String.self, forKey: .sender_id)
        kind = try container.decode(String.self, forKey: .kind)
        do {
            preview = try container.decodeIfPresent(String.self, forKey: .preview)
        } catch {
            preview = nil
        }
    }

    var validated: ClientMessageReplyMetadata? {
        guard let messageUUID = UUID(uuidString: message_id),
              let senderUUID = UUID(uuidString: sender_id),
              kind == "text" || kind == "file" else { return nil }
        return ClientMessageReplyMetadata(
            message_id: messageUUID.uuidString.lowercased(),
            sender_id: senderUUID.uuidString.lowercased(),
            kind: kind,
            preview: Self.normalizedPreview(preview)
        )
    }

    static func make(messageID: String, senderID: String, kind: String, preview: String?) -> ClientMessageReplyMetadata? {
        ClientMessageReplyMetadata(message_id: messageID, sender_id: senderID, kind: kind, preview: preview).validated
    }

    private static func normalizedPreview(_ rawValue: String?) -> String? {
        guard let rawValue,
              rawValue.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil else { return nil }
        var result = ""
        var scalarCount = 0
        for character in rawValue {
            let width = character.unicodeScalars.count
            guard scalarCount + width <= 200 else { break }
            result.append(character)
            scalarCount += width
        }
        return result.isEmpty ? nil : result
    }
}

struct DecodedClientMessagePayload: Equatable, Sendable {
    let content: MessageContent
    let replyTo: ClientMessageReplyMetadata?
}

struct ClientMessagePayload: Codable, Equatable, Sendable {
    let v: Int
    let kind: String
    let text: String?
    let file_id: String?
    let name: String?
    let mime: String?
    let size: Int?
    let file_key: String?
    let file_iv: String?
    let reply_to: ClientMessageReplyMetadata?

    enum CodingKeys: String, CodingKey {
        case v
        case kind
        case text
        case file_id
        case name
        case mime
        case size
        case file_key
        case file_iv
        case reply_to
    }

    init(
        v: Int,
        kind: String,
        text: String?,
        file_id: String?,
        name: String?,
        mime: String?,
        size: Int?,
        file_key: String?,
        file_iv: String?,
        reply_to: ClientMessageReplyMetadata? = nil
    ) {
        self.v = v
        self.kind = kind
        self.text = text
        self.file_id = file_id
        self.name = name
        self.mime = mime
        self.size = size
        self.file_key = file_key
        self.file_iv = file_iv
        self.reply_to = reply_to
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        v = try container.decode(Int.self, forKey: .v)
        kind = try container.decode(String.self, forKey: .kind)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        file_id = try container.decodeIfPresent(String.self, forKey: .file_id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        mime = try container.decodeIfPresent(String.self, forKey: .mime)
        size = try container.decodeIfPresent(Int.self, forKey: .size)
        file_key = try container.decodeIfPresent(String.self, forKey: .file_key)
        file_iv = try container.decodeIfPresent(String.self, forKey: .file_iv)
        do {
            if let decodedReply = try container.decodeIfPresent(ClientMessageReplyMetadata.self, forKey: .reply_to) {
                reply_to = decodedReply.validated
            } else {
                reply_to = nil
            }
        } catch {
            reply_to = nil
        }
    }

    static func text(_ text: String, replyTo: ClientMessageReplyMetadata? = nil) -> ClientMessagePayload {
        ClientMessagePayload(v: 1, kind: "text", text: text, file_id: nil,
                             name: nil, mime: nil, size: nil, file_key: nil, file_iv: nil, reply_to: replyTo)
    }

    static func file(_ attachment: ClientFileDescription, replyTo: ClientMessageReplyMetadata? = nil) -> ClientMessagePayload {
        ClientMessagePayload(v: 1, kind: "file", text: nil, file_id: attachment.fileID,
                             name: attachment.name, mime: attachment.mime, size: attachment.size,
                             file_key: attachment.keyBase64, file_iv: attachment.ivBase64, reply_to: replyTo)
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder.amini.encode(self)
        guard (text?.unicodeScalars.count ?? 0) <= 4000, data.count <= 16368 else {
            throw AppError.operationFailed("Сообщение слишком длинное.")
        }
        return data
    }

    static func decode(_ data: Data, type: String = "text") -> MessageContent {
        decodeDetailed(data, type: type).content
    }

    static func decodeDetailed(_ data: Data, type: String = "text") -> DecodedClientMessagePayload {
        guard !data.starts(with: [0xef, 0xbb, 0xbf]), !data.contains(0),
              String(data: data, encoding: .utf8) != nil,
              let payload = try? JSONDecoder.amini.decode(ClientMessagePayload.self, from: data),
              payload.v == 1, payload.kind == type else {
            return DecodedClientMessagePayload(content: .unsupported, replyTo: nil)
        }
        let content: MessageContent
        switch payload.kind {
        case "text":
            guard let text = payload.text, text.unicodeScalars.count <= 4000 else {
                return DecodedClientMessagePayload(content: .unsupported, replyTo: nil)
            }
            content = .text(text)
        case "file":
            guard let id = payload.file_id, UUID(uuidString: id) != nil,
                  let name = payload.name, !name.isEmpty, name != ".", name != "..", !name.contains("\\"),
                  name == URL(fileURLWithPath: name).lastPathComponent,
                  let mime = payload.mime, !mime.isEmpty,
                  let size = payload.size, size >= 0,
                  let key = payload.file_key, Data(base64Encoded: key)?.count == 32,
                  let iv = payload.file_iv, Data(base64Encoded: iv)?.count == 12 else {
                return DecodedClientMessagePayload(content: .unsupported, replyTo: nil)
            }
            content = .file(ClientFileDescription(fileID: id, name: name, mime: mime, size: size,
                                                  keyBase64: key, ivBase64: iv))
        default:
            return DecodedClientMessagePayload(content: .unsupported, replyTo: nil)
        }
        return DecodedClientMessagePayload(content: content, replyTo: payload.reply_to)
    }
}
