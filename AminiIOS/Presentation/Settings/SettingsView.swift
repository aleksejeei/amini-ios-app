import SwiftUI

@MainActor
struct SettingsView: View {
    @StateObject private var viewModel: SettingsViewModel
    @State private var showsPasswordSheet = false
    @State private var devicePendingRevocation: Device?
    @State private var showsLogoutConfirmation = false
    @State private var showsDeleteAccountConfirmation = false

    init(viewModel: SettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            accountSection
            securitySection
            devicesSection
            sessionSection
        }
        .navigationTitle("Настройки")
        .task {
            viewModel.send(.load)
        }
        .refreshable {
            viewModel.send(.load)
        }
        .sheet(isPresented: $showsPasswordSheet) {
            passwordSheet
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
        }
    }

    private var securitySection: some View {
        Section("Безопасность") {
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
        Section("Устройства") {
            if viewModel.state.devices.isEmpty && !viewModel.state.isLoading {
                Text("Список устройств пока недоступен")
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.state.devices) { device in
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
                        Button("Отозвать") {
                            devicePendingRevocation = device
                        }
                        .font(.caption)
                        .foregroundStyle(.red)
                    }
                }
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

        Section("Опасная зона") {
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
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Отмена") { showsPasswordSheet = false }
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
                    .disabled(viewModel.state.isChangingPassword)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
