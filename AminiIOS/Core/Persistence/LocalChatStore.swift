import Foundation

actor LocalChatStore {
    private let fileManager: FileManager
    private let fileURL: URL

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = base.appendingPathComponent("Amini", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        fileURL = directory.appendingPathComponent("chats.json")
    }

    func load() -> [Chat] {
        guard let data = try? Data(contentsOf: fileURL),
              let chats = try? JSONDecoder.amini.decode([Chat].self, from: data) else {
            return []
        }
        return sort(chats)
    }

    func save(_ chats: [Chat]) {
        do {
            let data = try JSONEncoder.amini.encode(sort(chats))
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            AppLogger.persistenceError("Chat cache write failed")
        }
    }

    func clear() {
        try? fileManager.removeItem(at: fileURL)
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
