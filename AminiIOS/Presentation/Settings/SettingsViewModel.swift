import Foundation
import Combine

@MainActor
final class SettingsViewModel: ObservableObject {
    struct State: Equatable {
        var user: User?
        var devices: [Device] = []
        var currentDeviceID: String?
        var serverURL = ""
        var isLoading = false
        var isChangingPassword = false
        var isDeletingAccount = false
        var currentPassword = ""
        var newPassword = ""
        var errorMessage: String?
        var infoMessage: String?
    }

    enum Action {
        case load
        case revokeDevice(Device)
        case currentPasswordChanged(String)
        case newPasswordChanged(String)
        case changePassword
        case deleteAccount
        case logout
    }

    @Published private(set) var state = State()

    private let userRepository: any UserRepository
    private let authRepository: any AuthRepository
    private let serverStore: ServerConfigurationStore
    private let onSignedOut: () -> Void
    private let onSessionInvalidated: () -> Void

    init(
        userRepository: any UserRepository,
        authRepository: any AuthRepository,
        serverStore: ServerConfigurationStore,
        onSignedOut: @escaping () -> Void,
        onSessionInvalidated: @escaping () -> Void
    ) {
        self.userRepository = userRepository
        self.authRepository = authRepository
        self.serverStore = serverStore
        self.onSignedOut = onSignedOut
        self.onSessionInvalidated = onSessionInvalidated
        var initial = State()
        initial.serverURL = serverStore.baseURLString
        self.state = initial
    }

    func send(_ action: Action) {
        switch action {
        case .load:
            load()
        case .revokeDevice(let device):
            revoke(device)
        case .currentPasswordChanged(let value):
            state.currentPassword = value
        case .newPasswordChanged(let value):
            state.newPassword = value
        case .changePassword:
            changePassword()
        case .deleteAccount:
            deleteAccount()
        case .logout:
            onSignedOut()
        }
    }

    private func load() {
        Task { [weak self] in
            guard let self else { return }
            self.state.isLoading = true
            self.state.user = await self.userRepository.currentUser()
            self.state.currentDeviceID = await self.userRepository.currentDeviceID()
            do {
                self.state.devices = try await self.userRepository.devices()
                self.state.errorMessage = nil
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
            self.state.isLoading = false
        }
    }

    private func revoke(_ device: Device) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.userRepository.revokeDevice(deviceID: device.id)
                if device.id == self.state.currentDeviceID {
                    self.onSessionInvalidated()
                } else {
                    self.send(.load)
                }
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteAccount() {
        guard !state.isDeletingAccount else { return }
        state.isDeletingAccount = true
        state.errorMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isDeletingAccount = false }
            do {
                try await self.authRepository.deleteAccount()
                self.onSessionInvalidated()
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func changePassword() {
        guard !state.currentPassword.isEmpty, !state.newPassword.isEmpty else {
            state.errorMessage = "Введите текущий и новый пароль."
            return
        }
        state.isChangingPassword = true
        state.errorMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isChangingPassword = false }
            do {
                try await self.authRepository.changePassword(
                    currentPassword: self.state.currentPassword,
                    newPassword: self.state.newPassword
                )
                self.onSessionInvalidated()
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }
}
