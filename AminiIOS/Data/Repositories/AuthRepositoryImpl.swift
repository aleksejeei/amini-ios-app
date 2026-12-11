import Foundation

private actor RefreshCoordinator {
    private var inFlight: Task<RefreshResponseDTO, Error>?

    func refresh(operation: @Sendable @escaping () async throws -> RefreshResponseDTO) async throws -> RefreshResponseDTO {
        if let inFlight {
            return try await inFlight.value
        }
        let task = Task { try await operation() }
        inFlight = task
        Task {
            _ = await task.result
            await finishRefresh()
        }
        return try await task.value
    }

    private func finishRefresh() {
        inFlight = nil
    }
}

final class AuthRepositoryImpl: AuthRepository, @unchecked Sendable {
    private let authAPI: AuthAPI
    private let userAPI: UserAPI
    private let sessionStore: SessionStore
    private let profileStore: CachedProfileStore
    private let deviceKeyManager: DeviceKeyManager
    private let deviceNameProvider: @Sendable () -> String
    private let refreshCoordinator = RefreshCoordinator()

    init(
        authAPI: AuthAPI,
        userAPI: UserAPI,
        sessionStore: SessionStore,
        profileStore: CachedProfileStore,
        deviceKeyManager: DeviceKeyManager,
        deviceNameProvider: @escaping @Sendable () -> String
    ) {
        self.authAPI = authAPI
        self.userAPI = userAPI
        self.sessionStore = sessionStore
        self.profileStore = profileStore
        self.deviceKeyManager = deviceKeyManager
        self.deviceNameProvider = deviceNameProvider
    }

    func register(username: String, password: String) async throws -> User {
        let dto = try await authAPI.register(username: username, password: password)
        return UserMapper.domain(dto)
    }

    func login(username: String, password: String) async throws -> User {
        let cachedUsername = profileStore.loadUser()?.username ?? profileStore.loadLastUsername()
        let storedDeviceID = profileStore.loadDeviceID()
        let canReuseDevice = storedDeviceID != nil && (cachedUsername == nil || cachedUsername?.lowercased() == username.lowercased())
        let initialDevice: DeviceLoginDTO
        if canReuseDevice, let storedDeviceID {
            initialDevice = .existing(deviceID: storedDeviceID)
        } else {
            initialDevice = .newDevice(name: deviceName())
        }

        let response: LoginResponseDTO
        do {
            response = try await authAPI.login(username: username, password: password, device: initialDevice)
        } catch let error as APIError {
            guard canReuseDevice, error.code == "INVALID_CREDENTIALS" else { throw error }
            response = try await authAPI.login(username: username, password: password, device: .newDevice(name: deviceName()))
        }

        let user = UserMapper.domain(response.user)
        let expiresAt = Date().addingTimeInterval(TimeInterval(response.expires_in))
        await sessionStore.setSession(AuthSession(
            user: user,
            deviceID: response.device_id,
            accessToken: response.access_token,
            expiresAt: expiresAt
        ))
        profileStore.saveUser(user)
        profileStore.saveLastUsername(user.username)
        profileStore.saveDeviceID(response.device_id)
        try? deviceKeyManager.ensureKeyPair(deviceID: response.device_id)
        try? await ensureDeviceKeyRegistered()
        return user
    }

    func restoreSession() async throws -> User? {
        guard profileStore.loadDeviceID() != nil, let cachedUser = profileStore.loadUser() else {
            return nil
        }
        do {
            return try await refreshSession(cachedUser: cachedUser)
        } catch let error as APIError {
            if isAuthFailure(error) {
                await sessionStore.clear()
                profileStore.clearSessionMetadata()
                return nil
            }
            throw error
        }
    }

    func refreshSession() async throws -> User {
        try await refreshSession(cachedUser: nil)
    }

    private func refreshSession(cachedUser explicitUser: User?) async throws -> User {
        guard let deviceID = (await sessionStore.deviceID()) ?? profileStore.loadDeviceID(),
              let user = (await sessionStore.user()) ?? explicitUser ?? profileStore.loadUser() else {
            throw AppError.missingSession
        }
        let initialLifecycleVersion = await sessionStore.sessionLifecycleVersion()
        let response = try await refreshCoordinator.refresh { [authAPI] in
            try await authAPI.refresh()
        }
        let expiresAt = Date().addingTimeInterval(TimeInterval(response.expires_in))
        let applyResult = await sessionStore.applyRefreshedSession(
            user: user,
            deviceID: deviceID,
            accessToken: response.access_token,
            expiresAt: expiresAt,
            expectedLifecycleVersion: initialLifecycleVersion
        )
        guard applyResult != .changed else {
            throw AppError.missingSession
        }
        try? await ensureDeviceKeyRegistered()
        return user
    }

    func logout() async {
        try? await authAPI.logout()
        await sessionStore.clear()
        profileStore.clearSessionMetadata()
    }

    func changePassword(currentPassword: String, newPassword: String) async throws {
        try await authAPI.changePassword(currentPassword: currentPassword, newPassword: newPassword)
        await sessionStore.clear()
        profileStore.clearSessionMetadata()
    }

    func deleteAccount() async throws {
        let deviceID = (await sessionStore.deviceID()) ?? profileStore.loadDeviceID()
        try await authAPI.deleteAccount()
        await sessionStore.clear()
        profileStore.clearSessionMetadata()
        profileStore.clearLastUsername()
        if let deviceID {
            profileStore.clearDeviceMetadata(deviceID: deviceID)
            deviceKeyManager.deletePrivateKey(deviceID: deviceID)
        }
    }

    func ensureDeviceKeyRegistered() async throws {
        try await ensureDeviceKeyRegistered(force: false)
    }

    func ensureDeviceKeyRegistered(force: Bool) async throws {
        guard let deviceID = (await sessionStore.deviceID()) ?? profileStore.loadDeviceID() else {
            throw AppError.missingSession
        }
        try deviceKeyManager.ensureKeyPair(deviceID: deviceID)
        if !force, profileStore.isDeviceKeyRegistered(deviceID: deviceID) {
            return
        }
        let publicKey = try deviceKeyManager.publicKeySPKIBase64(deviceID: deviceID)
        let response = try await userAPI.registerDeviceKey(pubkey: publicKey)
        guard response.device_id == deviceID else {
            throw AppError.invalidResponse
        }
        profileStore.setDeviceKeyRegistered(true, deviceID: deviceID)
    }

    private func isAuthFailure(_ error: APIError) -> Bool {
        [
            "TOKEN_MISSING", "TOKEN_INVALID", "TOKEN_EXPIRED",
            "REFRESH_EXPIRED", "TOKEN_REUSED", "INVALID_CREDENTIALS",
            "ACCOUNT_BLOCKED"
        ].contains(error.code)
    }

    private func deviceName() -> String {
        deviceNameProvider()
    }
}
