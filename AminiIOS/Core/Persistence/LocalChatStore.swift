import Foundation

actor LocalChatStore {
    private let fileManager: FileManager
    private let fileCrypto: LocalCacheCrypto
    private var fileURL: URL
    private let accountsDirectory: URL

    init(fileManager: FileManager = .default, fileCrypto: LocalCacheCrypto = LocalCacheCrypto()) {
        self.fileManager = fileManager
        self.fileCrypto = fileCrypto
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = base.appendingPathComponent("Amini", isDirectory: true)
        accountsDirectory = directory.appendingPathComponent("Accounts", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        fileURL = directory.appendingPathComponent("chats.json")
        Self.encryptPlaintextCacheFile(at: fileURL, fileCrypto: fileCrypto)
    }

    func activate(_ scope: StorageScope) throws {
        let directory = accountsDirectory.appendingPathComponent(scope.directoryName, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        fileURL = directory.appendingPathComponent("chats.json")
        Self.encryptPlaintextCacheFile(at: fileURL, fileCrypto: fileCrypto)
    }

    func load() -> [Chat] {
        guard let storedData = try? Data(contentsOf: fileURL),
              let data = decryptedData(storedData),
              let chats = try? JSONDecoder.amini.decode([Chat].self, from: data) else {
            return []
        }
        if !LocalCacheCrypto.isEncrypted(storedData) {
            try? saveDurably(chats)
        }
        return sort(chats)
    }

    func save(_ chats: [Chat]) {
        do {
            try saveDurably(chats)
        } catch {
            AppLogger.persistenceError("Chat cache write failed")
        }
    }

    func saveDurably(_ chats: [Chat]) throws {
        let plaintext = try JSONEncoder.amini.encode(sort(chats))
        let data = try fileCrypto.encrypt(plaintext, context: cacheContext)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    func clear() {
        try? fileManager.removeItem(at: fileURL)
    }

    private var cacheContext: String {
        "file/chats.json"
    }

    private func decryptedData(_ storedData: Data) -> Data? {
        if LocalCacheCrypto.isEncrypted(storedData) {
            return try? fileCrypto.decrypt(storedData, context: cacheContext)
        }
        return storedData
    }

    private static func encryptPlaintextCacheFile(at fileURL: URL, fileCrypto: LocalCacheCrypto) {
        guard let storedData = try? Data(contentsOf: fileURL),
              !LocalCacheCrypto.isEncrypted(storedData) else { return }
        let encrypted = try? fileCrypto.encrypt(storedData, context: "file/chats.json")
        try? encrypted?.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    private func sort(_ chats: [Chat]) -> [Chat] {
        chats.sorted { left, right in
            let leftDate = left.lastMessageAt ?? left.createdAt
            let rightDate = right.lastMessageAt ?? right.createdAt
            switch (leftDate, rightDate) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.displayTitle.localizedCaseInsensitiveCompare(right.displayTitle) == .orderedAscending
            }
        }
    }
}
