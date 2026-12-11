import Foundation

enum MessageContent: Equatable, Sendable {
    case text(String)
    case unsupported
}

struct ClientMessagePayload: Codable, Equatable, Sendable {
    let v: Int
    let kind: String
    let text: String?

    static func text(_ text: String) -> ClientMessagePayload {
        ClientMessagePayload(v: 1, kind: "text", text: text)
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
        default:
            return .unsupported
        }
    }
}
