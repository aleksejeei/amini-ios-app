import Foundation

protocol ChatRepository: Sendable {
    func chats() async throws -> [Chat]
    func cachedChats() async -> [Chat]
    func createGroup(name: String, memberIDs: [String]) async throws -> Chat
    func group(chatID: String) async throws -> Group
    func setNotificationsMuted(_ muted: Bool, chatID: String) async throws
}
