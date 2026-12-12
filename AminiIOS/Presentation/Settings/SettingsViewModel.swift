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
        var exportURL: URL?
        var isExporting = false
        var keyBackups: [KeyBackupInfo] = []
        var isProcessingBackup = false
        var serverDiagnostic: String?
    }

    enum Action {
        case load
        case revokeDevice(Device)
        case renameDevice(Device, String)
        case currentPasswordChanged(String)
        case newPasswordChanged(String)
        case changePassword
        case deleteAccount
        case logout
        case export
        case dismissExport
        case loadBackups
        case createBackup(String)
        case deleteBackup(String)
        case restoreHistory(String, String)
        case checkServer
    }

    @Published private(set) var state = State()

    private let userRepository: any UserRepository
    private let authRepository: any AuthRepository
    private let privacyRepository: any PrivacyRepository
    private let keyBackupRepository: any KeyBackupRepository
    private let diagnosticsRepository: any DiagnosticsRepository
    private let serverStore: ServerConfigurationStore
    private let onSignedOut: () -> Void
    private let onSessionInvalidated: () -> Void

    init(
        userRepository: any UserRepository,
        authRepository: any AuthRepository,
        privacyRepository: any PrivacyRepository,
        keyBackupRepository: any KeyBackupRepository,
        diagnosticsRepository: any DiagnosticsRepository,
        serverStore: ServerConfigurationStore,
        onSignedOut: @escaping () -> Void,
        onSessionInvalidated: @escaping () -> Void
    ) {
        self.userRepository = userRepository
        self.authRepository = authRepository
        self.privacyRepository = privacyRepository
        self.keyBackupRepository = keyBackupRepository
        self.diagnosticsRepository = diagnosticsRepository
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
        case .renameDevice(let device, let name):
            rename(device, name: name)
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
        case .export:
            exportData()
        case .dismissExport:
            if let url = state.exportURL { try? FileManager.default.removeItem(at: url) }
            state.exportURL = nil
        case .loadBackups:
            loadBackups()
        case .createBackup(let password):
            processBackup { try await self.keyBackupRepository.createBackup(password: password) }
        case .deleteBackup(let deviceID):
            processBackup { try await self.keyBackupRepository.deleteBackup(deviceID: deviceID) }
        case .restoreHistory(let sourceID, let password):
            processBackup {
                let count = try await self.keyBackupRepository.restoreHistory(
                    sourceDeviceID: sourceID, password: password
                )
                self.state.infoMessage = "Восстановлено конвертов: \(count)"
            }
        case .checkServer:
            Task { [weak self] in
                guard let self else { return }
                do {
                    let ready = try await self.diagnosticsRepository.checkServer()
                    self.state.serverDiagnostic = ready ? "Сервер и база данных доступны." : "Сервер недоступен."
                } catch {
                    self.state.serverDiagnostic = error.localizedDescription
                }
            }
        }
    }

    private func loadBackups() {
        Task { [weak self] in
            guard let self else { return }
            do {
                self.state.keyBackups = try await self.keyBackupRepository.backups()
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func processBackup(_ operation: @escaping () async throws -> Void) {
        guard !state.isProcessingBackup else { return }
        state.isProcessingBackup = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isProcessingBackup = false }
            do {
                try await operation()
                self.state.keyBackups = try await self.keyBackupRepository.backups()
                self.state.errorMessage = nil
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportData() {
        guard !state.isExporting else { return }
        state.isExporting = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isExporting = false }
            do {
                self.state.exportURL = try await self.privacyRepository.exportToTemporaryFile()
                self.state.errorMessage = nil
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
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

    private func rename(_ device: Device, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= 128 else {
            state.errorMessage = "Имя устройства должно содержать от 1 до 128 символов."
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.userRepository.renameDevice(deviceID: device.id, name: trimmed)
                self.send(.load)
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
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
