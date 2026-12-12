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

    static func text(_ text: String) -> ClientMessagePayload {
        ClientMessagePayload(v: 1, kind: "text", text: text, file_id: nil,
                             name: nil, mime: nil, size: nil, file_key: nil, file_iv: nil)
    }

    static func file(_ attachment: ClientFileDescription) -> ClientMessagePayload {
        ClientMessagePayload(v: 1, kind: "file", text: nil, file_id: attachment.fileID,
                             name: attachment.name, mime: attachment.mime, size: attachment.size,
                             file_key: attachment.keyBase64, file_iv: attachment.ivBase64)
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder.amini.encode(self)
        guard (text?.unicodeScalars.count ?? 0) <= 4000, data.count <= 16368 else {
            throw AppError.operationFailed("Сообщение слишком длинное.")
        }
        return data
    }

    static func decode(_ data: Data, type: String = "text") -> MessageContent {
        guard !data.starts(with: [0xef, 0xbb, 0xbf]), !data.contains(0),
              String(data: data, encoding: .utf8) != nil,
              let payload = try? JSONDecoder.amini.decode(ClientMessagePayload.self, from: data),
              payload.v == 1, payload.kind == type else {
            return .unsupported
        }
        switch payload.kind {
        case "text":
            guard let text = payload.text, text.unicodeScalars.count <= 4000 else { return .unsupported }
            return .text(text)
        case "file":
            guard let id = payload.file_id, UUID(uuidString: id) != nil,
                  let name = payload.name, !name.isEmpty, name != ".", name != "..", !name.contains("\\"),
                  name == URL(fileURLWithPath: name).lastPathComponent,
                  let mime = payload.mime, !mime.isEmpty,
                  let size = payload.size, size >= 0,
                  let key = payload.file_key, Data(base64Encoded: key)?.count == 32,
                  let iv = payload.file_iv, Data(base64Encoded: iv)?.count == 12 else { return .unsupported }
            return .file(ClientFileDescription(fileID: id, name: name, mime: mime, size: size,
                                               keyBase64: key, ivBase64: iv))
        default:
            return .unsupported
        }
    }
}
