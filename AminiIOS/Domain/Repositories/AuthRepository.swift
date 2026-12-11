import Foundation

protocol AuthRepository: Sendable {
    func register(username: String, password: String) async throws -> User
    func login(username: String, password: String) async throws -> User
    func restoreSession() async throws -> User?
    func refreshSession() async throws -> User
    func logout() async
    func changePassword(currentPassword: String, newPassword: String) async throws
    func deleteAccount() async throws
    func ensureDeviceKeyRegistered() async throws
}
