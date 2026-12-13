import SwiftUI

@MainActor
struct NewChatView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: NewChatViewModel
    let onDirectChat: (User) -> Void
    let onGroupCreated: (Chat) -> Void

    init(
        viewModel: NewChatViewModel,
        onDirectChat: @escaping (User) -> Void,
        onGroupCreated: @escaping (Chat) -> Void
    ) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onDirectChat = onDirectChat
        self.onGroupCreated = onGroupCreated
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Тип чата", selection: Binding(
                    get: { viewModel.state.mode },
                    set: { viewModel.send(.modeSelected($0)) }
                )) {
                    Text("Личный").tag(NewChatViewModel.Mode.direct)
                    Text("Группа").tag(NewChatViewModel.Mode.group)
                }
                .pickerStyle(.segmented)
                .padding()

                if viewModel.state.mode == .group {
                    TextField("Название группы", text: Binding(
                        get: { viewModel.state.groupName },
                        set: { viewModel.send(.groupNameChanged($0)) }
                    ))
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                }

                userList

                if let error = viewModel.state.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding()
                }

                if viewModel.state.mode == .group {
                    Button {
                        viewModel.send(.createGroup)
                    } label: {
                        HStack {
                            if viewModel.state.isCreatingGroup {
                                ProgressView().tint(.white)
                            }
                            Text("Создать группу")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.state.isCreatingGroup)
                    .padding()
                }
            }
            .navigationTitle("Новый чат")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Закрыть") { dismiss() }
                        .buttonStyle(LiquidGlassButtonStyle())
                }
            }
            .searchable(text: Binding(
                get: { viewModel.state.query },
                set: { viewModel.send(.queryChanged($0)) }
            ), prompt: "Поиск пользователей")
            .task {
                viewModel.start()
            }
            .onChange(of: viewModel.state.createdChat) { chat in
                if let chat {
                    onGroupCreated(chat)
                }
            }
        }
    }

    private var userList: some View {
        List(viewModel.state.users) { user in
            Button {
                if viewModel.state.mode == .direct {
                    onDirectChat(user)
                } else {
                    viewModel.send(.toggleUser(user))
                }
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 40, height: 40)
                        .overlay {
                            Text(String(user.username.prefix(1)).uppercased())
                                .font(.headline)
                                .foregroundStyle(Color.accentColor)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(user.username)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(user.online ? "в сети" : "не в сети")
                            .font(.caption)
                            .foregroundStyle(user.online ? Color.green : Color.secondary)
                    }
                    Spacer()
                    if viewModel.state.mode == .group {
                        Image(systemName: viewModel.state.selectedUserIDs.contains(user.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(viewModel.state.selectedUserIDs.contains(user.id) ? Color.accentColor : Color.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .overlay {
            if viewModel.state.isSearching {
                ProgressView()
            } else if viewModel.state.users.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "person.magnifyingglass")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Введите начало имени пользователя")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        }
    }
}
