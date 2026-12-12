import Foundation

enum MessageMapper {
    static func metadata(_ dto: MessageDTO, currentUserID: String) -> Message {
        Message(
            id: dto.id,
            chatID: dto.chatID,
            senderID: dto.senderID,
            clientMessageID: dto.clientMessageID,
            seq: dto.seq,
            type: MessageType(rawValue: dto.type) ?? .unknown,
            text: nil,
            createdAt: Date.fromUnixMilliseconds(dto.createdAt) ?? Date(),
            available: dto.available,
            status: status(dto.status, isOutgoing: dto.senderID == currentUserID),
            isOutgoing: dto.senderID == currentUserID,
            recipientID: nil,
            errorMessage: nil,
            senderDeviceID: dto.senderDeviceID
        )
    }

    static func status(_ raw: String?, isOutgoing: Bool) -> MessageStatus {
        switch raw?.lowercased() {
        case "sent": return .sent
        case "delivered": return .delivered
        case "read": return .read
        case "failed": return .failed
        default: return isOutgoing ? .sent : .received
        }
    }
}
