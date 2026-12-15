import Foundation
import SwiftUI
import UIKit

enum AppLockSettingsMode: Hashable {
    case setup
    case change
    case disable
}

private enum AppLockEntryStep {
    case current
    case newCode
    case confirmNew
}

@MainActor
struct AppLockSettingsSheet: View {
    @EnvironmentObject private var lockStore: AppLockStore
    @Environment(\.dismiss) private var dismiss
    @State private var step: AppLockEntryStep
    @State private var digits = ""
    @State private var currentPasscode = ""
    @State private var newPasscode = ""
    @State private var errorMessage: String?

    let mode: AppLockSettingsMode

    init(mode: AppLockSettingsMode) {
        self.mode = mode
        _step = State(initialValue: mode == .setup ? .newCode : .current)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemBackground).ignoresSafeArea()
                VStack(spacing: 0) {
                    Spacer()
                    VStack(spacing: 24) {
                        Text(prompt)
                            .font(.title3)
                        passcodeDots
                        Text(errorMessage ?? helperText ?? " ")
                            .font(.footnote)
                            .foregroundColor(errorMessage == nil ? Color(uiColor: .secondaryLabel) : Color.red)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 34)
                            .padding(.horizontal, 34)
                    }
                    Spacer()
                    keypad
                        .padding(.horizontal, 5)
                        .padding(.bottom, 8)
                }
            }
            .navigationTitle("Код-пароль")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .liquidGlassNavigationBar()
            .task { lockStore.refreshBiometry() }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: goBack) {
                        Image(systemName: "chevron.left")
                    }
                    .liquidGlassToolbarButton(circular: true)
                    .accessibilityLabel("Назад")
                }
            }
        }
    }

    private var prompt: String {
        switch step {
        case .current:
            return mode == .disable ? "Введите код-пароль" : "Введите текущий код-пароль"
        case .newCode:
            return mode == .setup ? "Введите код-пароль" : "Введите новый код-пароль"
        case .confirmNew:
            return mode == .setup ? "Повторите код-пароль" : "Повторите новый код-пароль"
        }
    }

    private var helperText: String? {
        guard errorMessage == nil else { return nil }
        if mode == .setup, step == .newCode {
            if lockStore.state.biometry != .none {
                return "\(lockStore.state.biometry.title) можно будет использовать вместо код-пароля. Забытый код-пароль нельзя восстановить."
            }
            return "Забытый код-пароль нельзя восстановить."
        }
        return nil
    }

    private var passcodeDots: some View {
        HStack(spacing: 18) {
            ForEach(0..<AppLockFormat.length, id: \.self) { index in
                ZStack {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.82), lineWidth: 1.3)
                    if index < digits.count {
                        Circle()
                            .fill(Color.primary)
                            .padding(1.5)
                    }
                }
                .frame(width: 13, height: 13)
            }
        }
        .animation(.easeInOut(duration: 0.08), value: digits.count)
    }

    private var keypad: some View {
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                digitKey("1")
                digitKey("2", letters: "ABC")
                digitKey("3", letters: "DEF")
            }
            HStack(spacing: 8) {
                digitKey("4", letters: "GHI")
                digitKey("5", letters: "JKL")
                digitKey("6", letters: "MNO")
            }
            HStack(spacing: 8) {
                digitKey("7", letters: "PQRS")
                digitKey("8", letters: "TUV")
                digitKey("9", letters: "WXYZ")
            }
            HStack(spacing: 8) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                digitKey("0")
                deleteKey
            }
        }
    }

    private func digitKey(_ digit: String, letters: String? = nil) -> some View {
        Button {
            appendDigit(digit)
        } label: {
            VStack(spacing: 0) {
                Text(digit)
                    .font(.system(size: 25, weight: .regular))
                if let letters {
                    Text(letters)
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(1)
                        .opacity(0.72)
                }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(keyBackground)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(PasscodePadButtonStyle())
    }

    private var deleteKey: some View {
        Button(action: deleteDigit) {
            Image(systemName: "delete.left")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(keyBackground)
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(PasscodePadButtonStyle())
        .accessibilityLabel("Стереть")
    }

    private var keyBackground: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color(uiColor: .secondarySystemFill))
    }

    private func appendDigit(_ digit: String) {
        guard digits.count < AppLockFormat.length else { return }
        errorMessage = nil
        digits.append(digit)
        guard digits.count == AppLockFormat.length else { return }
        let completed = digits
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            self.completeEntry(completed)
        }
    }

    private func deleteDigit() {
        guard !digits.isEmpty else { return }
        digits.removeLast()
        errorMessage = nil
    }

    private func completeEntry(_ entry: String) {
        guard digits == entry else { return }
        switch step {
        case .current:
            completeCurrentEntry(entry)
        case .newCode:
            newPasscode = entry
            digits = ""
            errorMessage = nil
            step = .confirmNew
        case .confirmNew:
            completeConfirmation(entry)
        }
    }

    private func completeCurrentEntry(_ entry: String) {
        if mode == .disable {
            do {
                try lockStore.disable(passcode: entry)
                dismiss()
            } catch {
                fail(error.localizedDescription)
            }
            return
        }
        do {
            try lockStore.verifyCurrentPasscode(entry)
            currentPasscode = entry
            digits = ""
            errorMessage = nil
            step = .newCode
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func completeConfirmation(_ entry: String) {
        guard entry == newPasscode else {
            newPasscode = ""
            digits = ""
            step = .newCode
            errorMessage = mode == .setup ? "Код-пароли не совпадают." : "Новые код-пароли не совпадают."
            return
        }
        do {
            if mode == .setup {
                try lockStore.enable(passcode: entry)
            } else {
                try lockStore.changePasscode(currentPasscode: currentPasscode, newPasscode: entry)
            }
            dismiss()
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        digits = ""
        errorMessage = message
    }

    private func goBack() {
        errorMessage = nil
        switch step {
        case .confirmNew:
            digits = ""
            newPasscode = ""
            step = .newCode
        case .newCode:
            digits = ""
            guard mode == .change else {
                dismiss()
                return
            }
            currentPasscode = ""
            step = .current
        case .current:
            dismiss()
        }
    }
}

private struct PasscodePadButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.58 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}
