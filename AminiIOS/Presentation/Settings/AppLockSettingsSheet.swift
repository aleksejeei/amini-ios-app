import Foundation
import SwiftUI

enum AppLockSettingsMode: Hashable {
    case setup
    case change
    case disable
}

@MainActor
struct AppLockSettingsSheet: View {
    @EnvironmentObject private var lockStore: AppLockStore
    @Environment(\.dismiss) private var dismiss
    @State private var passcode = ""
    @State private var newPasscode = ""
    @State private var confirmation = ""
    @State private var errorMessage: String?
    @State private var isClearingPasscodeProgrammatically = false

    let mode: AppLockSettingsMode

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(primaryPasscodePlaceholder, text: $passcode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: passcode) { newValue in
                            passcode = AppLockFormat.sanitized(newValue)
                            if isClearingPasscodeProgrammatically {
                                isClearingPasscodeProgrammatically = false
                            } else {
                                errorMessage = nil
                            }
                        }
                    if mode == .change {
                        SecureField("Новый код-пароль", text: $newPasscode)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: newPasscode) { newValue in
                                newPasscode = AppLockFormat.sanitized(newValue)
                                errorMessage = nil
                            }
                    }
                    if mode != .disable {
                        SecureField(confirmationPlaceholder, text: $confirmation)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: confirmation) { newValue in
                                confirmation = AppLockFormat.sanitized(newValue)
                                errorMessage = nil
                            }
                    }
                } footer: {
                    footerText
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button(submitTitle, role: mode == .disable ? .destructive : nil) {
                        submit()
                    }
                    .disabled(!canSubmit)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
    }

    private var primaryPasscodePlaceholder: String {
        switch mode {
        case .setup:
            return "Код-пароль из 6 цифр"
        case .change, .disable:
            return "Текущий код-пароль"
        }
    }

    private var confirmationPlaceholder: String {
        mode == .change ? "Повторите новый код-пароль" : "Повторите код-пароль"
    }

    private var navigationTitle: String {
        switch mode {
        case .setup: return "Код-пароль"
        case .change: return "Изменение"
        case .disable: return "Отключение"
        }
    }

    private var submitTitle: String {
        switch mode {
        case .setup: return "Включить код-пароль"
        case .change: return "Изменить код-пароль"
        case .disable: return "Отключить код-пароль"
        }
    }

    @ViewBuilder
    private var footerText: some View {
        switch mode {
        case .setup:
            if lockStore.state.biometry != .none {
                Text("После включения \(lockStore.state.biometry.title) можно будет использовать вместо код-пароля. Блокировка появится при следующем запуске приложения. Если забыть код-пароль, восстановить его нельзя.")
            } else {
                Text("Блокировка появится при следующем запуске приложения. На этом устройстве Face ID или Touch ID сейчас недоступен. Если забыть код-пароль, восстановить его нельзя.")
            }
        case .change:
            Text("Введите текущий код-пароль, затем выберите новый код из 6 цифр.")
        case .disable:
            Text("Для отключения защиты введите текущий код-пароль.")
        }
    }

    private var canSubmit: Bool {
        switch mode {
        case .setup:
            return AppLockFormat.isValid(passcode) && AppLockFormat.isValid(confirmation)
        case .change:
            return AppLockFormat.isValid(passcode) && AppLockFormat.isValid(newPasscode) && AppLockFormat.isValid(confirmation)
        case .disable:
            return AppLockFormat.isValid(passcode)
        }
    }

    private func submit() {
        errorMessage = nil
        switch mode {
        case .setup:
            guard passcode == confirmation else {
                errorMessage = "Код-пароли не совпадают."
                return
            }
            do {
                try lockStore.enable(passcode: passcode)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        case .change:
            guard newPasscode == confirmation else {
                errorMessage = "Новые код-пароли не совпадают."
                return
            }
            do {
                try lockStore.changePasscode(currentPasscode: passcode, newPasscode: newPasscode)
                dismiss()
            } catch {
                clearCurrentPasscode()
                errorMessage = error.localizedDescription
            }
        case .disable:
            do {
                try lockStore.disable(passcode: passcode)
                dismiss()
            } catch {
                clearCurrentPasscode()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func clearCurrentPasscode() {
        isClearingPasscodeProgrammatically = true
        passcode = ""
    }
}
