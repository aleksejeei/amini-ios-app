import Foundation
import SwiftUI
import UIKit

@MainActor
struct AppLockView: View {
    @EnvironmentObject private var lockStore: AppLockStore
    @State private var passcode = ""
    @State private var errorMessage: String?
    @State private var didAttemptBiometrics = false
    @State private var isClearingPasscodeProgrammatically = false
    @FocusState private var isPasscodeFocused: Bool

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 22) {
                Spacer()
                Image(systemName: "lock.shield")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(spacing: 8) {
                    Text("Amini заблокирован")
                        .font(.title2.weight(.semibold))
                    Text("Введите код-пароль из 6 цифр")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                SecureField("••••••", text: $passcode)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .font(.title2.monospacedDigit())
                    .frame(width: 190)
                    .focused($isPasscodeFocused)
                    .disabled(lockStore.state.isStorageUnavailable)
                    .onChange(of: passcode) { newValue in
                        let sanitized = AppLockFormat.sanitized(newValue)
                        if sanitized != newValue { passcode = sanitized }
                        if isClearingPasscodeProgrammatically {
                            isClearingPasscodeProgrammatically = false
                        } else {
                            errorMessage = nil
                        }
                        if AppLockFormat.isValid(sanitized) { unlock() }
                    }
                    .onSubmit(unlock)
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                } else if lockStore.state.isStorageUnavailable {
                    Text("Хранилище код-пароля недоступно. Данные не были разблокированы.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                Button("Разблокировать", action: unlock)
                    .buttonStyle(.borderedProminent)
                    .disabled(!AppLockFormat.isValid(passcode) || lockStore.state.isAuthenticating || lockStore.state.isStorageUnavailable)
                if lockStore.state.biometry != .none {
                    Button {
                        didAttemptBiometrics = true
                        authenticateWithBiometrics()
                    } label: {
                        Label(
                            "Использовать \(lockStore.state.biometry.title)",
                            systemImage: lockStore.state.biometry.systemImage
                        )
                    }
                    .buttonStyle(.bordered)
                    .disabled(lockStore.state.isAuthenticating)
                }
                Spacer()
            }
            .padding(.horizontal, 32)
        }
        .task {
            lockStore.refreshBiometry()
            isPasscodeFocused = true
            guard !didAttemptBiometrics, lockStore.state.biometry != .none else { return }
            didAttemptBiometrics = true
            authenticateWithBiometrics()
        }
    }

    private func unlock() {
        guard AppLockFormat.isValid(passcode), !lockStore.state.isStorageUnavailable else { return }
        do {
            try lockStore.unlock(passcode: passcode)
        } catch {
            isClearingPasscodeProgrammatically = true
            passcode = ""
            errorMessage = error.localizedDescription
        }
    }

    private func authenticateWithBiometrics() {
        Task {
            do {
                try await lockStore.unlockWithBiometrics()
            } catch {
                if let lockError = error as? AppLockError, lockError == .biometryCancelled {
                    return
                }
                errorMessage = error.localizedDescription
            }
        }
    }
}
