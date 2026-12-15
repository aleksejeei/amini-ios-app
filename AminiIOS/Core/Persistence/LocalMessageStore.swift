import Foundation

actor LocalMessageStore {
    private let fileManager: FileManager
    private let fileCrypto: LocalCacheCrypto
    private var rootDirectory: URL
    private let accountsDirectory: URL?

    init(fileManager: FileManager = .default, rootDirectory customRootDirectory: URL? = nil,
         fileCrypto: LocalCacheCrypto = LocalCacheCrypto()) {
        self.fileManager = fileManager
        self.fileCrypto = fileCrypto
        if let customRootDirectory {
            rootDirectory = customRootDirectory
            accountsDirectory = nil
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            rootDirectory = base.appendingPathComponent("Amini/Messages", isDirectory: true)
            accountsDirectory = base.appendingPathComponent("Amini/Accounts", isDirectory: true)
        }
        try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: rootDirectory.path)
        Self.encryptPlaintextCacheFiles(in: rootDirectory, fileManager: fileManager, fileCrypto: fileCrypto)
    }

    func activate(_ scope: StorageScope) throws {
        guard let accountsDirectory else { return }
        let directory = accountsDirectory.appendingPathComponent(scope.directoryName, isDirectory: true)
            .appendingPathComponent("Messages", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        rootDirectory = directory
        Self.encryptPlaintextCacheFiles(in: rootDirectory, fileManager: fileManager, fileCrypto: fileCrypto)
    }

    func messages(chatID: String) -> [Message] {
        let url = fileURL(chatID: chatID)
        guard let storedData = try? Data(contentsOf: url),
              let data = decryptedData(storedData, context: context(for: url)),
              let storedMessages = try? JSONDecoder.amini.decode([Message].self, from: data) else {
            return []
        }
        let normalized = normalizeAndDeduplicate(storedMessages)
        if normalized.changed || !LocalCacheCrypto.isEncrypted(storedData) {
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

    func message(clientMessageID: String, senderID: String) -> Message? {
        let canonicalID = canonicalClientMessageID(clientMessageID)
        let canonicalSenderID = senderID.lowercased()
        guard !canonicalID.isEmpty else { return nil }
        for file in messageFiles() {
            let chatID = file.deletingPathExtension().lastPathComponent
            if let message = messages(chatID: chatID).first(where: {
                canonicalClientMessageID($0.clientMessageID) == canonicalID &&
                    $0.senderID.lowercased() == canonicalSenderID
            }) {
                return message
            }
        }
        return nil
    }

    func upsert(_ message: Message) {
        do {
            try upsertDurably(message)
        } catch {
            AppLogger.persistenceError("Message cache write failed")
        }
    }

    func upsertDurably(_ message: Message) throws {
        var incoming = message
        incoming.clientMessageID = canonicalClientMessageID(incoming.clientMessageID)

        var messages = messages(chatID: incoming.chatID)
        if let index = messages.firstIndex(where: {
            $0.id == incoming.id || isSameLogicalMessage($0, incoming)
        }) {
            messages[index] = merge(existing: messages[index], incoming: incoming)
        } else if incoming.isOutgoing,
                  !incoming.clientMessageID.isEmpty,
                  let crossChatDuplicate = self.message(clientMessageID: incoming.clientMessageID, senderID: incoming.senderID),
                  crossChatDuplicate.chatID != incoming.chatID,
                  isCompatibleSenderDevice(crossChatDuplicate, incoming) {
            remove(messageID: crossChatDuplicate.id, chatID: crossChatDuplicate.chatID)
            messages.append(merge(existing: crossChatDuplicate, incoming: incoming))
        } else {
            messages.append(incoming)
        }
        try persist(sorted(messages), chatID: incoming.chatID)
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

    func replaceAllDurably(_ newMessages: [Message], chatID: String) throws {
        try persist(sorted(normalizeAndDeduplicate(newMessages).messages), chatID: chatID)
    }

    func applyStatusDurably(chatID: String, boundaryMessageID: String, status: MessageStatus, byUserID: String) throws -> (boundary: Message, changed: Bool)? {
        var messages = messages(chatID: chatID)
        guard let boundaryIndex = messages.firstIndex(where: { $0.id == boundaryMessageID }) else { return nil }
        let boundary = messages[boundaryIndex]
        var changed = false

        func update(_ index: Int, to newStatus: MessageStatus) {
            guard rank(newStatus) > rank(messages[index].status) else { return }
            messages[index].status = newStatus
            changed = true
        }

        update(boundaryIndex, to: status)
        if status == .read, let boundarySeq = boundary.seq {
            let readerID = byUserID.lowercased()
            for index in messages.indices {
                guard index != boundaryIndex, messages[index].senderID.lowercased() != readerID,
                      let seq = messages[index].seq, seq <= boundarySeq else { continue }
                update(index, to: .read)
            }
        }
        if changed {
            try persist(sorted(messages), chatID: chatID)
        }
        return (messages[boundaryIndex], changed)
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
            let storedData = try Data(contentsOf: url)
            guard let plaintext = decryptedData(storedData, context: context(for: url)) else { return nil }
            if !LocalCacheCrypto.isEncrypted(storedData) {
                try? saveEnvelope(plaintext, clientMessageID: clientMessageID)
            }
            return plaintext
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func saveEnvelope(_ data: Data, clientMessageID: String) throws {
        let url = try envelopeURL(clientMessageID)
        let encrypted = try fileCrypto.encrypt(data, context: context(for: url))
        try encrypted.write(to: url, options: [.atomic, .completeFileProtection])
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
        if merged.text == nil, merged.available, (merged.errorMessage == nil || merged.isOutgoing) {
            merged.text = existing.text
        }
        if merged.attachment == nil, merged.available, (merged.errorMessage == nil || merged.isOutgoing) {
            merged.attachment = existing.attachment
        }
        if merged.replyTo == nil {
            merged.replyTo = existing.replyTo
        }
        if rank(existing.status) > rank(incoming.status),
           !(existing.status == .sending && incoming.status == .failed) {
            merged.status = existing.status
        }
        if merged.recipientID == nil {
            merged.recipientID = existing.recipientID
        }
        if merged.senderDeviceID == nil {
            merged.senderDeviceID = existing.senderDeviceID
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
                $0.id == message.id || isSameLogicalMessage($0, message)
            }) {
                result[index] = mergeDuplicate(result[index], message)
                changed = true
            } else {
                result.append(message)
            }
        }
        return (result, changed)
    }

    private func isSameLogicalMessage(_ left: Message, _ right: Message) -> Bool {
        guard !left.clientMessageID.isEmpty, !right.clientMessageID.isEmpty,
              left.clientMessageID == right.clientMessageID,
              left.chatID == right.chatID,
              left.senderID.lowercased() == right.senderID.lowercased() else { return false }
        return isCompatibleSenderDevice(left, right)
    }

    private func isCompatibleSenderDevice(_ left: Message, _ right: Message) -> Bool {
        if let leftDevice = left.senderDeviceID?.lowercased(),
           let rightDevice = right.senderDeviceID?.lowercased() {
            return leftDevice == rightDevice
        }
        return true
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
            try persist(messages, chatID: chatID)
        } catch {
            AppLogger.persistenceError("Message cache write failed")
        }
    }

    private func persist(_ messages: [Message], chatID: String) throws {
        let plaintext = try JSONEncoder.amini.encode(messages)
        let url = fileURL(chatID: chatID)
        let data = try fileCrypto.encrypt(plaintext, context: context(for: url))
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func decryptedData(_ storedData: Data, context: String) -> Data? {
        if LocalCacheCrypto.isEncrypted(storedData) {
            return try? fileCrypto.decrypt(storedData, context: context)
        }
        return storedData
    }

    private func context(for url: URL) -> String {
        "file/\(url.lastPathComponent)"
    }

    private static func encryptPlaintextCacheFiles(in rootDirectory: URL, fileManager: FileManager, fileCrypto: LocalCacheCrypto) {
        let files = (try? fileManager.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where ["json", "envelope"].contains(file.pathExtension) {
            guard let storedData = try? Data(contentsOf: file),
                  !LocalCacheCrypto.isEncrypted(storedData),
                  let encrypted = try? fileCrypto.encrypt(storedData, context: "file/\(file.lastPathComponent)") else { continue }
            try? encrypted.write(to: file, options: [.atomic, .completeFileProtection])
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
