import SwiftUI

@MainActor
struct AuthView: View {
    @StateObject private var viewModel: AuthViewModel

    init(viewModel: AuthViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    modePicker
                    form
                    actions
                }
                .frame(maxWidth: 430)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("Amini")
                .font(.largeTitle.weight(.bold))
            Text("Простой и приватный мессенджер")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 28)
    }

    private var modePicker: some View {
        Picker("Режим", selection: Binding(
            get: { viewModel.state.mode },
            set: { viewModel.send(.modeSelected($0)) }
        )) {
            Text("Вход").tag(AuthViewModel.Mode.login)
            Text("Регистрация").tag(AuthViewModel.Mode.register)
        }
        .pickerStyle(.segmented)
    }

    private var form: some View {
        VStack(spacing: 14) {
            TextField("Имя пользователя", text: Binding(
                get: { viewModel.state.username },
                set: { viewModel.send(.usernameChanged($0)) }
            ))
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding()
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))

            SecureField("Пароль", text: Binding(
                get: { viewModel.state.password },
                set: { viewModel.send(.passwordChanged($0)) }
            ))
            .textContentType(viewModel.state.mode == .login ? .password : .newPassword)
            .padding()
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))

            if viewModel.state.mode == .register {
                Toggle(isOn: Binding(
                    get: { viewModel.state.consentAccepted },
                    set: { viewModel.send(.consentChanged($0)) }
                )) {
                    Text("Я принимаю политику конфиденциальности")
                        .font(.footnote)
                }
                .toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if viewModel.state.showsServerSettings {
                TextField("Адрес сервера", text: Binding(
                    get: { viewModel.state.serverURL },
                    set: { viewModel.send(.serverURLChanged($0)) }
                ))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding()
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                viewModel.send(.submit)
            } label: {
                HStack {
                    if viewModel.state.isLoading {
                        ProgressView().tint(.white)
                    }
                    Text(viewModel.state.mode == .login ? "Войти" : "Создать аккаунт")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(viewModel.state.isLoading)

            Button(viewModel.state.showsServerSettings ? "Скрыть сервер" : "Изменить сервер") {
                viewModel.send(.toggleServerSettings)
            }
            .font(.footnote)

            if let info = viewModel.state.infoMessage {
                Text(info)
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
            }

            if let error = viewModel.state.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
        }
    }
}

private extension ToggleStyle where Self == CheckboxToggleStyle {
    static var checkbox: CheckboxToggleStyle { CheckboxToggleStyle() }
}

private struct CheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? Color.accentColor : Color.secondary)
                    .font(.title3)
                configuration.label
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
    }
}
