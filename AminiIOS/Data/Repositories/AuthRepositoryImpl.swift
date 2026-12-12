import Foundation

private actor RefreshCoordinator {
    private var inFlight: Task<RefreshResponseDTO, Error>?

    func refresh(operation: @Sendable @escaping () async throws -> RefreshResponseDTO) async throws -> RefreshResponseDTO {
        if let inFlight {
            return try await inFlight.value
        }
        let task = Task { try await operation() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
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
        let binding = try profileStore.binding(username: username)
        let initialDevice: DeviceLoginDTO
        var reusedBoundDevice = false
        if let binding, (try? deviceKeyManager.publicKeySPKIBase64(deviceID: binding.deviceID)) != nil {
            initialDevice = .existing(deviceID: binding.deviceID)
            reusedBoundDevice = true
        } else {
            initialDevice = .newDevice(name: deviceName())
        }

        var response: LoginResponseDTO
        do {
            response = try await authAPI.login(username: username, password: password, device: initialDevice)
        } catch let error as APIError where binding != nil && error.code == "TOKEN_INVALID" {
            response = try await authAPI.login(username: username, password: password,
                                               device: .newDevice(name: deviceName()))
            reusedBoundDevice = false
        }
        let user = UserMapper.domain(response.user)
        guard user.username.lowercased() == username.lowercased(),
              !response.access_token.isEmpty, response.expires_in > 0,
              response.token_type.lowercased() == "bearer",
              UUID(uuidString: response.device_id) != nil, UUID(uuidString: user.id) != nil,
              !reusedBoundDevice || binding?.deviceID == response.device_id,
              (binding?.userID ?? user.id) == user.id else { throw AppError.invalidResponse }
        if !reusedBoundDevice {
            try deviceKeyManager.ensureKeyPair(deviceID: response.device_id)
        }
        let expiresAt = Date().addingTimeInterval(TimeInterval(response.expires_in))
        await sessionStore.setSession(AuthSession(
            user: user,
            deviceID: response.device_id,
            accessToken: response.access_token,
            expiresAt: expiresAt
        ))
        do {
            try await ensureDeviceKeyRegistered()
            try profileStore.saveBinding(username: user.username, userID: user.id, deviceID: response.device_id)
        } catch {
            try? await authAPI.logout()
            await sessionStore.clear()
            profileStore.clearSessionMetadata()
            throw error
        }
        profileStore.saveDeviceID(response.device_id)
        profileStore.saveUser(user)
        return user
    }

    func restoreSession() async throws -> User? {
        guard let cachedDeviceID = profileStore.loadDeviceID(), let cachedUser = profileStore.loadUser(),
              let binding = try? profileStore.binding(username: cachedUser.username),
              binding.deviceID == cachedDeviceID,
              binding.userID == nil || binding.userID == cachedUser.id else {
            return nil
        }
        do {
            let user = try await refreshSession(cachedUser: cachedUser)
            try await ensureDeviceKeyRegistered()
            return user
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
        guard !response.access_token.isEmpty, response.expires_in > 0,
              response.token_type.lowercased() == "bearer" else {
            throw AppError.invalidResponse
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
        return user
    }

    func logout() async {
        try? await authAPI.logout()
        await sessionStore.clear()
        profileStore.clearSessionMetadata()
    }

    func changePassword(currentPassword: String, newPassword: String) async throws {
        try await authAPI.changePassword(currentPassword: currentPassword, newPassword: newPassword)
    }

    func deleteAccount() async throws {
        let username = (await sessionStore.user())?.username ?? profileStore.loadUser()?.username
        let deviceID = (await sessionStore.deviceID()) ?? profileStore.loadDeviceID()
        try await authAPI.deleteAccount()
        profileStore.clearLastUsername()
        if let username { profileStore.clearDeviceMetadata(username: username) }
        if let deviceID {
            deviceKeyManager.deletePrivateKey(deviceID: deviceID)
        }
    }

    func ensureDeviceKeyRegistered() async throws {
        guard let session = await sessionStore.currentSession() else { throw AppError.missingSession }
        let deviceID = session.deviceID
        let publicKey = try deviceKeyManager.publicKeySPKIBase64(deviceID: deviceID)
        let fingerprint = try DeviceKeyManager.fingerprint(publicKey)
        let keys = try await userAPI.keys(userID: session.user.id)
        guard keys.user_id == session.user.id, await sessionStore.deviceID() == deviceID else {
            throw AppError.invalidResponse
        }
        try profileStore.trust(fingerprint: fingerprint, userID: session.user.id, deviceID: deviceID)
        if let published = keys.devices.first(where: { $0.device_id == deviceID }) {
            guard published.pubkey == publicKey, published.fingerprint == fingerprint else {
                throw DeviceKeyError.operationFailed("Опубликованный ключ устройства не совпадает с локальным.")
            }
        } else {
            let response = try await userAPI.registerDeviceKey(pubkey: publicKey)
            guard response.device_id == deviceID, response.fingerprint == fingerprint else {
                throw AppError.deviceKeyUnavailable
            }
        }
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
