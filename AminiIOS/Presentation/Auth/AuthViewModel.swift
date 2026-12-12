import Foundation
import Combine

@MainActor
final class AuthViewModel: ObservableObject {
    enum Mode: Equatable {
        case login
        case register
    }

    struct State: Equatable {
        var mode: Mode = .login
        var username = ""
        var password = ""
        var consentAccepted = false
        var serverURL = ""
        var showsServerSettings = false
        var isLoading = false
        var errorMessage: String?
        var infoMessage: String?
    }

    enum Action {
        case modeSelected(Mode)
        case usernameChanged(String)
        case passwordChanged(String)
        case consentChanged(Bool)
        case serverURLChanged(String)
        case toggleServerSettings
        case submit
    }

    @Published private(set) var state: State

    private let authRepository: any AuthRepository
    private let serverStore: ServerConfigurationStore
    private let onAuthenticated: (User) -> Void

    init(
        authRepository: any AuthRepository,
        serverStore: ServerConfigurationStore,
        onAuthenticated: @escaping (User) -> Void
    ) {
        self.authRepository = authRepository
        self.serverStore = serverStore
        self.onAuthenticated = onAuthenticated
        var initial = State()
        initial.serverURL = serverStore.baseURLString
        self.state = initial
    }

    func send(_ action: Action) {
        switch action {
        case .modeSelected(let mode):
            state.mode = mode
            state.errorMessage = nil
            state.infoMessage = nil
        case .usernameChanged(let value):
            state.username = value
            state.errorMessage = nil
        case .passwordChanged(let value):
            state.password = value
            state.errorMessage = nil
        case .consentChanged(let value):
            state.consentAccepted = value
            state.errorMessage = nil
        case .serverURLChanged(let value):
            state.serverURL = value
        case .toggleServerSettings:
            state.showsServerSettings.toggle()
        case .submit:
            submit()
        }
    }

    private func submit() {
        guard !state.isLoading else { return }
        state.errorMessage = nil
        state.infoMessage = nil

        let username = state.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = state.password
        guard !username.isEmpty, !password.isEmpty else {
            state.errorMessage = "Введите имя пользователя и пароль."
            return
        }
        if state.mode == .register {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
            guard username.count >= 3, username.count <= 50,
                  username.rangeOfCharacter(from: allowed.inverted) == nil,
                  username.unicodeScalars.allSatisfy({ $0.isASCII }),
                  username.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")) != nil else {
                state.errorMessage = "Имя пользователя должно быть от 3 до 50 символов: латинские буквы, цифры, точка, дефис или подчёркивание."
                return
            }
            guard (10...64).contains(password.unicodeScalars.count) else {
                state.errorMessage = "Пароль должен содержать от 10 до 64 символов."
                return
            }
            guard state.consentAccepted else {
                state.errorMessage = "Для регистрации нужно принять политику конфиденциальности."
                return
            }
        }

        do {
            try serverStore.setBaseURL(state.serverURL)
        } catch {
            state.errorMessage = error.localizedDescription
            return
        }

        state.isLoading = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isLoading = false }
            do {
                switch self.state.mode {
                case .login:
                    let user = try await self.authRepository.login(username: username, password: password)
                    self.state.password = ""
                    self.onAuthenticated(user)
                case .register:
                    _ = try await self.authRepository.register(username: username, password: password)
                    self.state.mode = .login
                    self.state.infoMessage = "Аккаунт создан. Теперь войдите."
                    self.state.errorMessage = nil
                }
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }
}
