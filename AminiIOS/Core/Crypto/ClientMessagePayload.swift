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
        try JSONEncoder.amini.encode(self)
    }

    static func decode(_ data: Data) -> MessageContent {
        guard let payload = try? JSONDecoder.amini.decode(ClientMessagePayload.self, from: data), payload.v == 1 else {
            return .unsupported
        }
        switch payload.kind {
        case "text":
            guard let text = payload.text else { return .unsupported }
            return .text(text)
        default:
            return .unsupported
        }
    }
}
