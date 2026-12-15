import Foundation
import SwiftUI
import UIKit

@MainActor
struct SettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var appLockStore: AppLockStore
    @StateObject private var viewModel: SettingsViewModel
    @State private var showsPasswordSheet = false
    @State private var devicePendingRevocation: Device?
    @State private var devicePendingRename: Device?
    @State private var deviceRenameText = ""
    @State private var showsLogoutConfirmation = false
    @State private var showsDeleteAccountConfirmation = false
    @State private var showsBackupSheet = false
    @State private var backupPassword = ""
    @State private var recoveryPassword = ""
    @State private var backupForRecovery: KeyBackupInfo?
    @State private var backupPendingDeletion: KeyBackupInfo?
    @State private var showsRevokedDevices = false
    @State private var appLockSheetMode: AppLockSettingsMode?
    @State private var showsAppLockActions = false

    init(viewModel: SettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            accountSection
            securitySection
            devicesSection
            backupsSection
            sessionSection
        }
        .navigationTitle("Настройки")
        .navigationBarTitleDisplayMode(.inline)
        .liquidGlassNavigationBar()
        .task {
            viewModel.send(.load)
            viewModel.send(.loadBackups)
        }
        .refreshable {
            viewModel.send(.load)
        }
        .sheet(isPresented: $showsPasswordSheet) {
            passwordSheet
        }
        .sheet(isPresented: $showsBackupSheet, onDismiss: { backupPassword = "" }) {
            NavigationStack {
                Form {
                    SecureField("Отдельный пароль резервной копии", text: $backupPassword)
                    Text("Сохраните этот пароль отдельно от пароля входа. Без него копию нельзя прочитать.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Создать зашифрованную копию") {
                        viewModel.send(.createBackup(backupPassword))
                        backupPassword = ""
                        showsBackupSheet = false
                    }
                    .disabled(backupPassword.isEmpty || viewModel.state.isProcessingBackup)
                }
                .navigationTitle("Копия ключа")
                .navigationBarTitleDisplayMode(.inline)
                .liquidGlassNavigationBar()
            }
        }
        .sheet(isPresented: Binding(
            get: { appLockSheetMode != nil },
            set: { if !$0 { appLockSheetMode = nil } }
        )) {
            if let appLockSheetMode {
                AppLockSettingsSheet(mode: appLockSheetMode)
            }
        }
        .confirmationDialog("Код-пароль", isPresented: $showsAppLockActions) {
            Button("Изменить код-пароль") {
                appLockSheetMode = .change
            }
            Button("Отключить код-пароль", role: .destructive) {
                appLockSheetMode = .disable
            }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(item: $backupForRecovery, onDismiss: { recoveryPassword = "" }) { backup in
            NavigationStack {
                Form {
                    Text("Исходное устройство: \(backup.deviceID)")
                        .font(.footnote).textSelection(.enabled)
                    SecureField("Пароль резервной копии", text: $recoveryPassword)
                    Button("Восстановить доступную историю") {
                        viewModel.send(.restoreHistory(backup.deviceID, recoveryPassword))
                        recoveryPassword = ""
                        backupForRecovery = nil
                    }
                    .disabled(recoveryPassword.isEmpty || viewModel.state.isProcessingBackup)
                }
                .navigationTitle("Восстановление")
                .navigationBarTitleDisplayMode(.inline)
                .liquidGlassNavigationBar()
            }
        }
        .confirmationDialog("Удалить резервную копию?", isPresented: Binding(
            get: { backupPendingDeletion != nil },
            set: { if !$0 { backupPendingDeletion = nil } }
        )) {
            Button("Удалить копию", role: .destructive) {
                if let backup = backupPendingDeletion {
                    viewModel.send(.deleteBackup(backup.deviceID))
                }
                backupPendingDeletion = nil
            }
        } message: {
            Text("Доступ к старой истории на новом устройстве может быть утрачен.")
        }
        .sheet(isPresented: Binding(
            get: { viewModel.state.exportURL != nil },
            set: { if !$0 { viewModel.send(.dismissExport) } }
        )) {
            if let url = viewModel.state.exportURL {
                ExportShareSheet(fileURL: url)
            }
        }
        .confirmationDialog(
            "Отозвать устройство?",
            isPresented: Binding(
                get: { devicePendingRevocation != nil },
                set: { if !$0 { devicePendingRevocation = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Отозвать", role: .destructive) {
                if let device = devicePendingRevocation {
                    viewModel.send(.revokeDevice(device))
                }
                devicePendingRevocation = nil
            }
            Button("Отмена", role: .cancel) {
                devicePendingRevocation = nil
            }
        } message: {
            if let device = devicePendingRevocation {
                Text("«\(device.name)» потеряет доступ к аккаунту. Это действие нельзя отменить.")
            }
        }
        .alert("Имя устройства", isPresented: Binding(
            get: { devicePendingRename != nil },
            set: { if !$0 { devicePendingRename = nil } }
        )) {
            TextField("Название", text: $deviceRenameText)
            Button("Сохранить") {
                if let device = devicePendingRename {
                    viewModel.send(.renameDevice(device, deviceRenameText))
                }
                devicePendingRename = nil
            }
            Button("Отмена", role: .cancel) {
                devicePendingRename = nil
            }
        }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $showsLogoutConfirmation, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) {
                viewModel.send(.logout)
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("На этом устройстве будут удалены локальные копии сообщений, включая неотправленные.")
        }
        .confirmationDialog("Удалить аккаунт навсегда?", isPresented: $showsDeleteAccountConfirmation, titleVisibility: .visible) {
            Button("Удалить навсегда", role: .destructive) {
                viewModel.send(.deleteAccount)
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Аккаунт будет анонимизирован, устройства и сессии отозваны. Это действие необратимо.")
        }
    }

    private var accountSection: some View {
        Section("Аккаунт") {
            HStack {
                Text("Имя")
                Spacer()
                Text(viewModel.state.user?.username ?? "—")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Сервер")
                Spacer()
                Text(viewModel.state.serverURL)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button {
                viewModel.send(.export)
            } label: {
                HStack {
                    Text("Экспортировать данные")
                    if viewModel.state.isExporting { ProgressView() }
                }
            }
            .disabled(viewModel.state.isExporting)
            NavigationLink("Администрирование / аудит") {
                AdminView(model: container.makeAdminViewModel())
            }
            Button("Проверить доступность сервера") { viewModel.send(.checkServer) }
            if let diagnostic = viewModel.state.serverDiagnostic {
                Text(diagnostic).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var securitySection: some View {
        Section("Безопасность") {
            Button {
                if appLockStore.state.isEnabled {
                    showsAppLockActions = true
                } else {
                    appLockSheetMode = .setup
                }
            } label: {
                HStack {
                    Image(systemName: appLockStore.state.isEnabled ? "lock.fill" : "lock.open")
                        .foregroundStyle(appLockStore.state.isEnabled ? Color.green : Color.secondary)
                    Text("Код-пароль")
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(appLockStore.state.isEnabled ? "Включен" : "Выключен")
                        .foregroundStyle(.secondary)
                }
            }
            Button("Сменить пароль") {
                showsPasswordSheet = true
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.green)
                Text("Сообщения шифруются на устройстве. Сервер хранит только зашифрованные данные.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var devicesSection: some View {
        let activeDevices = viewModel.state.devices.filter { !$0.isRevoked }
        let revokedDevices = viewModel.state.devices.filter { $0.isRevoked }

        return Section("Устройства") {
            if viewModel.state.devices.isEmpty && !viewModel.state.isLoading {
                Text("Список устройств пока недоступен")
                    .foregroundStyle(.secondary)
            } else if activeDevices.isEmpty && !viewModel.state.isLoading {
                Text("Нет активных устройств")
                    .foregroundStyle(.secondary)
            }
            ForEach(activeDevices) { device in
                deviceRow(device)
            }
            if !revokedDevices.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showsRevokedDevices.toggle()
                    }
                } label: {
                    HStack {
                        Text(showsRevokedDevices ? "Скрыть отозванные" : "Показать отозванные (\(revokedDevices.count))")
                        Spacer()
                        Image(systemName: showsRevokedDevices ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.footnote)
                if showsRevokedDevices {
                    ForEach(revokedDevices) { device in
                        deviceRow(device)
                    }
                }
            }
        }
    }

    private func deviceRow(_ device: Device) -> some View {
        HStack(spacing: 12) {
            Image(systemName: device.isRevoked ? "iphone.slash" : "iphone")
                .foregroundStyle(device.isRevoked ? Color.red : Color.accentColor)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(device.name)
                        .font(.headline)
                    if device.id == viewModel.state.currentDeviceID {
                        Text("это устройство")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }
                if let fingerprint = device.fingerprint, !fingerprint.isEmpty {
                    Text(fingerprint)
                        .textSelection(.enabled)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                if device.isRevoked {
                    Text("отозвано")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            if !device.isRevoked {
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Переименовать") {
                        deviceRenameText = device.name
                        devicePendingRename = device
                    }
                    Button("Отозвать") {
                        devicePendingRevocation = device
                    }
                    .foregroundStyle(.red)
                }
                .font(.caption)
            }
        }
    }

    private var backupsSection: some View {
        Section("Резервные копии ключей") {
            Button("Создать копию этого устройства") { showsBackupSheet = true }
                .disabled(viewModel.state.isProcessingBackup)
            ForEach(viewModel.state.keyBackups) { backup in
                VStack(alignment: .leading, spacing: 6) {
                    Text(backup.deviceID)
                        .font(.caption.monospaced()).textSelection(.enabled)
                    Text("Обновлено \(backup.updatedAt.formatted())")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        if backup.deviceID != viewModel.state.currentDeviceID {
                            Button("Восстановить") { backupForRecovery = backup }
                                .disabled(viewModel.state.isProcessingBackup)
                        }
                        Button("Удалить копию", role: .destructive) { backupPendingDeletion = backup }
                            .disabled(viewModel.state.isProcessingBackup)
                    }
                    .buttonStyle(.borderless)
                }
            }
            if viewModel.state.isProcessingBackup { ProgressView("Обработка ключей…") }
            if let info = viewModel.state.infoMessage {
                Text(info).font(.footnote)
            }
        }
    }

    @ViewBuilder private var sessionSection: some View {
        Section {
            if let error = viewModel.state.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button(role: .destructive) {
                showsLogoutConfirmation = true
            } label: {
                Text("Выйти")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } header: {
            Text("Сессия")
        }

        Section {
            Button(role: .destructive) {
                showsDeleteAccountConfirmation = true
            } label: {
                HStack {
                    if viewModel.state.isDeletingAccount {
                        ProgressView()
                    }
                    Text("Удалить аккаунт")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .disabled(viewModel.state.isDeletingAccount)
        } header: {
            Text("Опасная зона")
        } footer: {
            Color.clear
                .frame(height: 72)
        }
    }

    private var passwordSheet: some View {
        NavigationStack {
            Form {
                SecureField("Текущий пароль", text: Binding(
                    get: { viewModel.state.currentPassword },
                    set: { viewModel.send(.currentPasswordChanged($0)) }
                ))
                SecureField("Новый пароль", text: Binding(
                    get: { viewModel.state.newPassword },
                    set: { viewModel.send(.newPasswordChanged($0)) }
                ))
                if let error = viewModel.state.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Text("После смены пароля все сессии будут завершены.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Смена пароля")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Отмена") { showsPasswordSheet = false }
                        .liquidGlassToolbarButton()
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        viewModel.send(.changePassword)
                    } label: {
                        if viewModel.state.isChangingPassword {
                            ProgressView()
                        } else {
                            Text("Сохранить")
                        }
                    }
                    .liquidGlassToolbarButton()
                    .disabled(viewModel.state.isChangingPassword)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ExportShareSheet: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
