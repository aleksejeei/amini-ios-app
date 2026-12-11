import Foundation

actor LocalMessageStore {
    private let fileManager: FileManager
    private let rootDirectory: URL

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        rootDirectory = base.appendingPathComponent("Amini/Messages", isDirectory: true)
        try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: rootDirectory.path)
    }

    func messages(chatID: String) -> [Message] {
        let url = fileURL(chatID: chatID)
        guard let data = try? Data(contentsOf: url),
              let messages = try? JSONDecoder.amini.decode([Message].self, from: data) else {
            return []
        }
        return sorted(messages)
    }

    func upsert(_ message: Message) {
        var messages = messages(chatID: message.chatID)
        if let index = messages.firstIndex(where: { $0.id == message.id || ($0.clientMessageID == message.clientMessageID && $0.chatID == message.chatID) }) {
            messages[index] = merge(existing: messages[index], incoming: message)
        } else {
            messages.append(message)
        }
        save(sorted(messages), chatID: message.chatID)
    }

    func replaceAll(_ newMessages: [Message], chatID: String) {
        save(sorted(newMessages), chatID: chatID)
    }

    func pendingOutgoingMessages() -> [Message] {
        guard let files = try? fileManager.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else {
            return []
        }
        var result: [Message] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let messages = try? JSONDecoder.amini.decode([Message].self, from: data) else {
                continue
            }
            result.append(contentsOf: messages.filter { $0.isOutgoing && ($0.status == .sending || $0.status == .failed) })
        }
        return result.sorted { $0.createdAt < $1.createdAt }
    }

    func clear() {
        guard let files = try? fileManager.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.pathExtension == "json" {
            try? fileManager.removeItem(at: file)
        }
    }

    private func merge(existing: Message, incoming: Message) -> Message {
        var merged = incoming
        if merged.text == nil {
            merged.text = existing.text
        }
        if rank(existing.status) > rank(incoming.status), incoming.status != .sending {
            merged.status = existing.status
        }
        if merged.recipientID == nil {
            merged.recipientID = existing.recipientID
        }
        if merged.errorMessage == nil {
            merged.errorMessage = existing.errorMessage
        }
        return merged
    }

    private func rank(_ status: MessageStatus) -> Int {
        switch status {
        case .failed, .unavailable: return 0
        case .sending: return 1
        case .received: return 2
        case .sent: return 3
        case .delivered: return 4
        case .read: return 5
        }
    }

    private func sorted(_ messages: [Message]) -> [Message] {
        messages.sorted {
            if $0.createdAt == $1.createdAt {
                return ($0.seq ?? 0) < ($1.seq ?? 0)
            }
            return $0.createdAt < $1.createdAt
        }
    }

    private func save(_ messages: [Message], chatID: String) {
        do {
            let data = try JSONEncoder.amini.encode(messages)
            let url = fileURL(chatID: chatID)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            AppLogger.persistenceError("Message cache write failed")
        }
    }

    private func fileURL(chatID: String) -> URL {
        let safe = chatID.replacingOccurrences(of: "/", with: "_")
        return rootDirectory.appendingPathComponent("\(safe).json")
    }
}
