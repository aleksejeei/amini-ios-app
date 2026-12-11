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
    private let chatRepositoryImpl: ChatRepositoryImpl
    private let messageRepositoryImpl: MessageRepositoryImpl

    init() {
        let serverStore = ServerConfigurationStore()
        let sessionStore = SessionStore()
        let keychain = KeychainStore()
        let profileStore = CachedProfileStore(keychain: keychain, serverStore: serverStore)
        let deviceKeyManager = DeviceKeyManager()
        let deviceName = "\(UIDevice.current.model), iOS \(UIDevice.current.systemVersion)"
        let httpClient = HTTPClient(baseURLProvider: { serverStore.baseURL }, tokenStore: sessionStore)
        let authAPI = AuthAPI(http: httpClient)
        let userAPI = UserAPI(http: httpClient)
        let chatAPI = ChatAPI(http: httpClient)
        let authRepository = AuthRepositoryImpl(
            authAPI: authAPI,
            userAPI: userAPI,
            sessionStore: sessionStore,
            profileStore: profileStore,
            deviceKeyManager: deviceKeyManager,
            deviceNameProvider: { deviceName }
        )
        httpClient.refreshHandler = {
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
            }
        )

        let crypto = MessageCrypto(deviceKeyManager: deviceKeyManager)
        let localMessageStore = LocalMessageStore()
        let localChatStore = LocalChatStore()
        let syncStateStore = SyncStateStore()
        let messageRepository = MessageRepositoryImpl(
            chatAPI: chatAPI,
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
            user = restored
            await startMessagingServices()
        } catch {
            AppLogger.networkError("Session restore failed: \(error.localizedDescription)")
            if profileStore.loadDeviceID() != nil, let cachedUser = profileStore.loadUser() {
                user = cachedUser
                await startMessagingServices()
            }
        }
    }

    func didAuthenticate(user: User) async {
        self.user = user
        await startMessagingServices()
    }

    func signOut() async {
        let deviceID = await sessionStore.deviceID() ?? profileStore.loadDeviceID()
        await messageRepositoryImpl.stop()
        await realtimeService.stop()
        await authRepositoryImpl.logout()
        httpClient.clearCookies()
        await clearLocalMessageCaches()
        if let deviceID {
            syncStateStore.clear(deviceID: deviceID)
        }
        user = nil
        isRealtimeConnected = false
    }

    func sessionBecameInvalid() async {
        let deviceID = await sessionStore.deviceID() ?? profileStore.loadDeviceID()
        await messageRepositoryImpl.stop()
        await realtimeService.stop()
        await sessionStore.clear()
        profileStore.clearSessionMetadata()
        httpClient.clearCookies()
        await clearLocalMessageCaches()
        if let deviceID {
            syncStateStore.clear(deviceID: deviceID)
        }
        user = nil
        isRealtimeConnected = false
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

    func makeNewChatViewModel() -> NewChatViewModel {
        NewChatViewModel(userRepository: userRepositoryImpl, chatRepository: chatRepositoryImpl)
    }

    func makeSettingsViewModel() -> SettingsViewModel {
        SettingsViewModel(
            userRepository: userRepositoryImpl,
            authRepository: authRepositoryImpl,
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

    private func startMessagingServices() async {
        await messageRepositoryImpl.start()
        await realtimeService.start()
    }

    private func setRealtimeConnected(_ connected: Bool) {
        isRealtimeConnected = connected
    }
}
