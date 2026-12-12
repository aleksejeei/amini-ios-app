import Foundation

protocol ChatRepository: Sendable {
    func chats() async throws -> [Chat]
    func cachedChats() async -> [Chat]
    func createGroup(name: String, memberIDs: [String]) async throws -> Chat
    func groups() async throws -> [Chat]
    func group(chatID: String) async throws -> GroupDetails
    func addMember(chatID: String, userID: String, role: GroupRole) async throws
    func changeMemberRole(chatID: String, userID: String, role: GroupRole) async throws
    func removeMember(chatID: String, userID: String) async throws
    func setNotificationsMuted(_ muted: Bool, chatID: String) async throws
}
