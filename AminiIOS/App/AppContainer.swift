import Foundation
import Combine
import SwiftUI
import UIKit

@MainActor
final class AppContainer: ObservableObject {
    @Published private(set) var user: User?
    @Published private(set) var isRestoringSession = true
    @Published private(set) var isRealtimeConnected = false

    let serverConfigurationStore: ServerConfigurationStore
    let networkMonitor: NetworkMonitor
    let appLockStore: AppLockStore
    let bottomActionSheetPresenter: BottomActionSheetPresenter

    private let sessionStore: SessionStore
    private let keychainStore: KeychainStore
    private let profileStore: CachedProfileStore
    private let httpClient: HTTPClient
    private let realtimeService: RealtimeService

    private let localChatStore: LocalChatStore
    private let localMessageStore: LocalMessageStore
    private let syncStateStore: SyncStateStore
    private let authRepositoryImpl: AuthRepositoryImpl
    private let userRepositoryImpl: UserRepositoryImpl
    private let privacyRepositoryImpl: PrivacyRepositoryImpl
    private let adminRepositoryImpl: AdminRepositoryImpl
    private let keyBackupRepositoryImpl: KeyBackupRepositoryImpl
    private let diagnosticsRepositoryImpl: DiagnosticsRepositoryImpl
    private let chatRepositoryImpl: ChatRepositoryImpl
    private let messageRepositoryImpl: MessageRepositoryImpl
    private var sessionTransitionTask: Task<Void, Never>?

    init() {
        let serverStore = ServerConfigurationStore()
        let sessionStore = SessionStore()
        let keychain = KeychainStore()
        let profileStore = CachedProfileStore(keychain: keychain, serverStore: serverStore)
        let deviceKeyManager = DeviceKeyManager()
        let deviceName = "\(UIDevice.current.model), iOS \(UIDevice.current.systemVersion)"
        let refreshCookieStore = RefreshCookieStore(keychain: keychain, serverProvider: { serverStore.baseURLString })
        let httpClient = HTTPClient(
            baseURLProvider: { serverStore.baseURL },
            tokenStore: sessionStore,
            refreshCookieStore: refreshCookieStore
        )
        let authAPI = AuthAPI(http: httpClient)
        let userAPI = UserAPI(http: httpClient)
        let chatAPI = ChatAPI(http: httpClient)
        let fileAPI = FileAPI(http: httpClient)
        let privacyAPI = PrivacyAPI(http: httpClient)
        let adminAPI = AdminAPI(http: httpClient)
        let recoveryAPI = RecoveryAPI(http: httpClient)
        let diagnosticsAPI = DiagnosticsAPI(http: httpClient)
        let authRepository = AuthRepositoryImpl(
            authAPI: authAPI,
            userAPI: userAPI,
            sessionStore: sessionStore,
            profileStore: profileStore,
            deviceKeyManager: deviceKeyManager,
            deviceNameProvider: { deviceName }
        )
        httpClient.refreshHandler = { [weak authRepository] in
            guard let authRepository else { return false }
            _ = try await authRepository.refreshSession()
            return true
        }

        let realtimeService = RealtimeService(
            baseURLProvider: { serverStore.baseURL },
            accessTokenProvider: {
                if let session = await sessionStore.currentSession(),
                   session.expiresAt.timeIntervalSinceNow > 30 {
                    return session.accessToken
                }
                _ = try await authRepository.refreshSession()
                guard let token = await sessionStore.accessToken() else { throw AppError.missingAccessToken }
                return token
            },
            refreshedTokenProvider: {
                _ = try await authRepository.refreshSession()
                guard let token = await sessionStore.accessToken() else { throw AppError.missingAccessToken }
                return token
            },
            identityProvider: {
                guard let current = await sessionStore.currentSession() else { return nil }
                return (userID: current.user.id, deviceID: current.deviceID)
            }
        )

        let crypto = MessageCrypto(deviceKeyManager: deviceKeyManager)
        let localCacheCrypto = LocalCacheCrypto(keychain: keychain)
        let localMessageStore = LocalMessageStore(fileCrypto: localCacheCrypto)
        let localChatStore = LocalChatStore(fileCrypto: localCacheCrypto)
        let syncStateStore = SyncStateStore()
        let messageRepository = MessageRepositoryImpl(
            chatAPI: chatAPI,
            fileAPI: fileAPI,
            userAPI: userAPI,
            realtimeService: realtimeService,
            crypto: crypto,
            sessionStore: sessionStore,
            profileStore: profileStore,
            messageStore: localMessageStore,
            chatStore: localChatStore,
            syncStateStore: syncStateStore,
            deviceKeyRegistrar: {
                try await authRepository.ensureDeviceKeyRegistered()
            }
        )

        self.serverConfigurationStore = serverStore
        self.networkMonitor = NetworkMonitor()
        self.appLockStore = AppLockStore(keychain: keychain)
        self.bottomActionSheetPresenter = BottomActionSheetPresenter()
        self.sessionStore = sessionStore
        self.keychainStore = keychain
        self.profileStore = profileStore
        self.httpClient = httpClient
        self.realtimeService = realtimeService
        self.localChatStore = localChatStore
        self.localMessageStore = localMessageStore
        self.syncStateStore = syncStateStore
        self.authRepositoryImpl = authRepository
        self.userRepositoryImpl = UserRepositoryImpl(userAPI: userAPI, sessionStore: sessionStore, profileStore: profileStore)
        self.privacyRepositoryImpl = PrivacyRepositoryImpl(api: privacyAPI)
        self.adminRepositoryImpl = AdminRepositoryImpl(api: adminAPI)
        self.keyBackupRepositoryImpl = KeyBackupRepositoryImpl(
            api: recoveryAPI, userAPI: userAPI, messages: messageRepository, keys: deviceKeyManager,
            sessionStore: sessionStore, profileStore: profileStore
        )
        self.diagnosticsRepositoryImpl = DiagnosticsRepositoryImpl(api: diagnosticsAPI)
        self.chatRepositoryImpl = ChatRepositoryImpl(chatAPI: chatAPI, userAPI: userAPI, sessionStore: sessionStore, chatStore: localChatStore, messageStore: localMessageStore)
        self.messageRepositoryImpl = messageRepository

        self.httpClient.authenticationFailureHandler = { [weak self] in
            await self?.sessionBecameInvalid()
        }
        Task { [weak self] in
            guard let self else { return }
            let stream = realtimeService.events()
            for await event in stream {
                if case .connected = event {
                    self.setRealtimeConnected(true)
                } else if case .disconnected = event {
                    self.setRealtimeConnected(false)
                }
            }
        }
    }

    var isAuthenticated: Bool {
        user != nil
    }

    func bootstrap() async {
        defer { isRestoringSession = false }
        do {
            guard let restored = try await authRepositoryImpl.restoreSession() else { return }
            try await activateStorage(for: restored)
            user = restored
            await startMessagingServices()
        } catch {
            AppLogger.networkError("Session restore failed: \(error.localizedDescription)")
            guard allowsOfflineRestore(after: error),
                  let currentDeviceID = profileStore.loadDeviceID(),
                  let cachedUser = profileStore.loadUser(),
                  let binding = try? profileStore.binding(username: cachedUser.username),
                  binding.deviceID == currentDeviceID,
                  binding.userID == cachedUser.id else { return }
            do {
                try await activateStorage(for: cachedUser)
                user = cachedUser
                await startMessagingServices()
            } catch {
                AppLogger.persistenceError("Unable to activate account cache")
            }
        }
    }

    private func allowsOfflineRestore(after error: Error) -> Bool {
        if error is URLError { return true }
        if let apiError = error as? APIError {
            return apiError.statusCode == nil || apiError.statusCode == 429 || (apiError.statusCode ?? 0) >= 500
        }
        guard let appError = error as? AppError else { return false }
        return appError == .networkUnavailable || appError == .offline
    }

    func didAuthenticate(user: User) async {
        do {
            try await activateStorage(for: user)
            self.user = user
            await startMessagingServices()
        } catch {
            AppLogger.persistenceError("Unable to activate account cache")
            await authRepositoryImpl.logout()
            httpClient.clearCookies()
            self.user = nil
        }
    }

    func signOut() async {
        if sessionTransitionTask != nil { return }
        let task = Task { [weak self] in
            guard let self else { return }
            let deviceID = await self.sessionStore.deviceID() ?? self.profileStore.loadDeviceID()
            let userID = (await self.sessionStore.user())?.id ?? self.profileStore.loadUser()?.id
            let server = self.profileStore.server
            await self.messageRepositoryImpl.stop()
            await self.realtimeService.stop()
            await self.authRepositoryImpl.logout()
            self.httpClient.clearCookies()
            if let deviceID, let userID {
                self.removeAccountStorage(server: server, userID: userID, deviceID: deviceID)
                self.syncStateStore.clear(server: server, userID: userID, deviceID: deviceID)
            } else {
                await self.clearLocalMessageCaches()
            }
            self.user = nil
            self.isRealtimeConnected = false
        }
        sessionTransitionTask = task
        await task.value
        sessionTransitionTask = nil
    }

    func sessionBecameInvalid() async {
        if sessionTransitionTask != nil { return }
        let task = Task { [weak self] in
            guard let self else { return }
            let deviceID = await self.sessionStore.deviceID() ?? self.profileStore.loadDeviceID()
            let userID = (await self.sessionStore.user())?.id ?? self.profileStore.loadUser()?.id
            let server = self.profileStore.server
            await self.messageRepositoryImpl.stop()
            await self.realtimeService.stop()
            await self.sessionStore.clear()
            self.profileStore.clearSessionMetadata()
            self.httpClient.clearCookies()
            if let deviceID, let userID {
                self.removeAccountStorage(server: server, userID: userID, deviceID: deviceID)
                self.syncStateStore.clear(server: server, userID: userID, deviceID: deviceID)
            } else {
                await self.clearLocalMessageCaches()
            }
            self.user = nil
            self.isRealtimeConnected = false
        }
        sessionTransitionTask = task
        await task.value
        sessionTransitionTask = nil
    }

    func makeAuthViewModel() -> AuthViewModel {
        AuthViewModel(
            authRepository: authRepositoryImpl,
            serverStore: serverConfigurationStore,
            onAuthenticated: { [weak self] user in
                Task { await self?.didAuthenticate(user: user) }
            }
        )
    }

    func makeChatListViewModel() -> ChatListViewModel {
        ChatListViewModel(chatRepository: chatRepositoryImpl, messageRepository: messageRepositoryImpl)
    }

    func makeConversationViewModel(chat: Chat?, peer: User?) -> ConversationViewModel {
        ConversationViewModel(
            chat: chat,
            peer: peer,
            messageRepository: messageRepositoryImpl,
            userRepository: userRepositoryImpl
        )
    }

    func makeGroupMembersViewModel(chatID: String) -> GroupMembersViewModel {
        GroupMembersViewModel(chatID: chatID, chats: chatRepositoryImpl, people: userRepositoryImpl)
    }

    func makeAdminViewModel() -> AdminViewModel {
        AdminViewModel(repository: adminRepositoryImpl, currentUserID: user?.id ?? "")
    }

    func makeNewChatViewModel() -> NewChatViewModel {
        NewChatViewModel(userRepository: userRepositoryImpl, chatRepository: chatRepositoryImpl)
    }

    func makeSettingsViewModel() -> SettingsViewModel {
        SettingsViewModel(
            userRepository: userRepositoryImpl,
            authRepository: authRepositoryImpl,
            privacyRepository: privacyRepositoryImpl,
            keyBackupRepository: keyBackupRepositoryImpl,
            diagnosticsRepository: diagnosticsRepositoryImpl,
            serverStore: serverConfigurationStore,
            onSignedOut: { [weak self] in
                Task { await self?.signOut() }
            },
            onSessionInvalidated: { [weak self] in
                Task { await self?.sessionBecameInvalid() }
            }
        )
    }

    private func clearLocalMessageCaches() async {
        await localChatStore.clear()
        await localMessageStore.clear()
    }

    private func removeAccountStorage(server: String, userID: String, deviceID: String) {
        let scope = StorageScope(server: server, userID: userID, deviceID: deviceID)
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let directory = base.appendingPathComponent("Amini/Accounts/\(scope.directoryName)", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
    }

    private func activateStorage(for user: User) async throws {
        guard let deviceID = await sessionStore.deviceID() ?? profileStore.loadDeviceID() else {
            throw AppError.missingSession
        }
        let scope = StorageScope(server: profileStore.server, userID: user.id, deviceID: deviceID)
        try await localChatStore.activate(scope)
        try await localMessageStore.activate(scope)
    }

    private func startMessagingServices() async {
        await realtimeService.setAuthenticationFailureHandler { [weak self] in
            await self?.sessionBecameInvalid()
        }
        await messageRepositoryImpl.start()
        await realtimeService.start()
    }

    private func setRealtimeConnected(_ connected: Bool) {
        isRealtimeConnected = connected
    }
}
