import Foundation

actor LocalMessageStore {
    private let fileManager: FileManager
    private let rootDirectory: URL

    init(fileManager: FileManager = .default, rootDirectory customRootDirectory: URL? = nil) {
        self.fileManager = fileManager
        if let customRootDirectory {
            rootDirectory = customRootDirectory
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            rootDirectory = base.appendingPathComponent("Amini/Messages", isDirectory: true)
        }
        try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: rootDirectory.path)
    }

    func messages(chatID: String) -> [Message] {
        let url = fileURL(chatID: chatID)
        guard let data = try? Data(contentsOf: url),
              let storedMessages = try? JSONDecoder.amini.decode([Message].self, from: data) else {
            return []
        }
        let normalized = normalizeAndDeduplicate(storedMessages)
        if normalized.changed {
            save(sorted(normalized.messages), chatID: chatID)
        }
        return sorted(normalized.messages)
    }

    func message(clientMessageID: String) -> Message? {
        let canonicalID = canonicalClientMessageID(clientMessageID)
        guard !canonicalID.isEmpty else { return nil }
        for file in messageFiles() {
            let chatID = file.deletingPathExtension().lastPathComponent
            if let message = messages(chatID: chatID).first(where: { canonicalClientMessageID($0.clientMessageID) == canonicalID }) {
                return message
            }
        }
        return nil
    }

    func upsert(_ message: Message) {
        var incoming = message
        incoming.clientMessageID = canonicalClientMessageID(incoming.clientMessageID)

        var messages = messages(chatID: incoming.chatID)
        if let index = messages.firstIndex(where: {
            $0.id == incoming.id
                || (!$0.clientMessageID.isEmpty && $0.clientMessageID == incoming.clientMessageID && $0.chatID == incoming.chatID)
        }) {
            messages[index] = merge(existing: messages[index], incoming: incoming)
        } else if incoming.isOutgoing,
                  !incoming.clientMessageID.isEmpty,
                  let crossChatDuplicate = self.message(clientMessageID: incoming.clientMessageID),
                  crossChatDuplicate.chatID != incoming.chatID {
            remove(messageID: crossChatDuplicate.id, chatID: crossChatDuplicate.chatID)
            messages.append(merge(existing: crossChatDuplicate, incoming: incoming))
        } else {
            messages.append(incoming)
        }
        save(sorted(messages), chatID: incoming.chatID)
    }

    func remove(messageID: String, chatID: String) {
        var messages = messages(chatID: chatID)
        let countBeforeRemoval = messages.count
        messages.removeAll { $0.id == messageID }
        if messages.count != countBeforeRemoval {
            save(sorted(messages), chatID: chatID)
        }
    }

    func replaceAll(_ newMessages: [Message], chatID: String) {
        save(sorted(normalizeAndDeduplicate(newMessages).messages), chatID: chatID)
    }

    func pendingOutgoingMessages() -> [Message] {
        var result: [Message] = []
        for file in messageFiles() {
            let chatID = file.deletingPathExtension().lastPathComponent
            result.append(contentsOf: messages(chatID: chatID).filter {
                $0.isOutgoing && ($0.status == .sending || $0.status == .failed)
            })
        }
        return result.sorted { $0.createdAt < $1.createdAt }
    }

    private func envelopeURL(_ clientMessageID: String) throws -> URL {
        guard let id = UUID(uuidString: clientMessageID) else { throw AppError.invalidResponse }
        return rootDirectory.appendingPathComponent("\(id.uuidString).envelope")
    }

    func savedEnvelope(clientMessageID: String) throws -> Data? {
        let url = try envelopeURL(clientMessageID)
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func saveEnvelope(_ data: Data, clientMessageID: String) throws {
        try data.write(to: envelopeURL(clientMessageID), options: [.atomic, .completeFileProtection])
    }

    func removeEnvelope(clientMessageID: String) throws {
        try fileManager.removeItem(at: envelopeURL(clientMessageID))
    }

    func clear() {
        let files = (try? fileManager.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where ["json", "envelope"].contains(file.pathExtension) {
            try? fileManager.removeItem(at: file)
        }
    }

    private func merge(existing: Message, incoming: Message) -> Message {
        var merged = incoming
        if merged.text == nil, merged.available, merged.errorMessage == nil {
            merged.text = existing.text
        }
        if rank(existing.status) > rank(incoming.status),
           !(existing.status == .sending && incoming.status == .failed) {
            merged.status = existing.status
        }
        if merged.recipientID == nil {
            merged.recipientID = existing.recipientID
        }
        return merged
    }

    private func mergeDuplicate(_ first: Message, _ second: Message) -> Message {
        let firstIsLocalPlaceholder = first.id.hasPrefix("local-")
        let secondIsLocalPlaceholder = second.id.hasPrefix("local-")
        if firstIsLocalPlaceholder != secondIsLocalPlaceholder {
            let local = firstIsLocalPlaceholder ? first : second
            let server = firstIsLocalPlaceholder ? second : first
            return merge(existing: local, incoming: server)
        }
        if rank(second.status) > rank(first.status) {
            return merge(existing: first, incoming: second)
        }
        return merge(existing: second, incoming: first)
    }

    private func normalizeAndDeduplicate(_ input: [Message]) -> (messages: [Message], changed: Bool) {
        var result: [Message] = []
        var changed = false

        for storedMessage in input {
            var message = storedMessage
            let canonicalID = canonicalClientMessageID(message.clientMessageID)
            if canonicalID != message.clientMessageID {
                message.clientMessageID = canonicalID
                changed = true
            }

            if let index = result.firstIndex(where: {
                $0.id == message.id
                    || (!$0.clientMessageID.isEmpty && $0.clientMessageID == message.clientMessageID && $0.chatID == message.chatID)
            }) {
                result[index] = mergeDuplicate(result[index], message)
                changed = true
            } else {
                result.append(message)
            }
        }
        return (result, changed)
    }

    private func canonicalClientMessageID(_ value: String) -> String {
        value.lowercased()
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

    private func messageFiles() -> [URL] {
        guard let files = try? fileManager.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else {
            return []
        }
        return files.filter { $0.pathExtension == "json" }
    }

    private func fileURL(chatID: String) -> URL {
        let safe = chatID.replacingOccurrences(of: "/", with: "_")
        return rootDirectory.appendingPathComponent("\(safe).json")
    }
}
