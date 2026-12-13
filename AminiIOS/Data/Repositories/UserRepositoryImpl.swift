import Foundation

final class UserRepositoryImpl: UserRepository, @unchecked Sendable {
    private let userAPI: UserAPI
    private let sessionStore: SessionStore
    private let profileStore: CachedProfileStore

    init(userAPI: UserAPI, sessionStore: SessionStore, profileStore: CachedProfileStore) {
        self.userAPI = userAPI
        self.sessionStore = sessionStore
        self.profileStore = profileStore
    }

    func searchUsers(query: String, limit: Int, cursor: String?) async throws -> (users: [User], nextCursor: String?) {
        let response = try await userAPI.searchUsers(query: query, limit: limit, cursor: cursor)
        return (response.items.map(UserMapper.domain), response.next_cursor)
    }

    func userDirectory() async throws -> [User] {
        try await userAPI.userDirectory().map(UserMapper.domain)
    }

    func devices() async throws -> [Device] {
        let response = try await userAPI.devices()
        return response.items.map(UserMapper.domain)
    }

    func renameDevice(deviceID: String, name: String) async throws {
        try await userAPI.renameDevice(deviceID: deviceID, name: name)
    }

    func revokeDevice(deviceID: String) async throws {
        try await userAPI.revokeDevice(deviceID: deviceID)
    }

    func currentDeviceID() async -> String? {
        await sessionStore.deviceID() ?? profileStore.loadDeviceID()
    }

    func currentUser() async -> User? {
        await sessionStore.user() ?? profileStore.loadUser()
    }
}
