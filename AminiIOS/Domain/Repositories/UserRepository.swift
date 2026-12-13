import Foundation

protocol UserRepository: Sendable {
    func searchUsers(query: String, limit: Int, cursor: String?) async throws -> (users: [User], nextCursor: String?)
    func userDirectory() async throws -> [User]
    func devices() async throws -> [Device]
    func renameDevice(deviceID: String, name: String) async throws
    func revokeDevice(deviceID: String) async throws
    func currentDeviceID() async -> String?
    func currentUser() async -> User?
}
