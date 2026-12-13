import Foundation

enum GroupSenderDisplay {
    static func name(for message: Message, chatKind: ChatKind?, senderNames: [String: String],
                     senderNamesReady: Bool) -> String? {
        guard chatKind == .group, !message.isOutgoing else { return nil }
        if let username = senderNames[message.senderID.lowercased()] { return username }
        return senderNamesReady ? message.senderID : nil
    }
}
