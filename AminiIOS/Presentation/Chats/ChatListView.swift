import SwiftUI

@MainActor
struct ChatListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel: ChatListViewModel
    @Binding private var path: NavigationPath
    @State private var showsNewChat = false
    @State private var pendingDirectUser: User?
    @State private var pendingGroupChat: Chat?

    init(viewModel: ChatListViewModel, path: Binding<NavigationPath>) {
        _viewModel = StateObject(wrappedValue: viewModel)
        _path = path
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if viewModel.state.isLoading && viewModel.state.chats.isEmpty {
                    ProgressView("Загружаем чаты…")
                } else if viewModel.state.chats.isEmpty {
                    emptyState
                } else {
                    chatList
                }
            }
            .navigationTitle(viewModel.state.isConnected ? "Чаты" : "Подключение")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        if !viewModel.state.isConnected {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(viewModel.state.isConnected ? "Чаты" : "Подключение")
                            .font(.headline)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showsNewChat = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .offset(y: -1)
                    }
                    .liquidGlassToolbarButton(circular: true, prominent: true)
                    .accessibilityLabel("Новый чат")
                }
            }
            .refreshable {
                viewModel.refresh()
            }
            .sheet(isPresented: $showsNewChat, onDismiss: openPendingConversation) {
                NewChatView(
                    viewModel: container.makeNewChatViewModel(),
                    onDirectChat: { user in
                        pendingDirectUser = user
                        showsNewChat = false
                    },
                    onGroupCreated: { chat in
                        pendingGroupChat = chat
                        showsNewChat = false
                    }
                )
            }
            .navigationDestination(for: User.self) { user in
                ConversationView(
                    viewModel: container.makeConversationViewModel(chat: nil, peer: user),
                    onBack: popCurrentConversation
                )
            }
            .navigationDestination(for: Chat.self) { chat in
                ConversationView(
                    viewModel: container.makeConversationViewModel(chat: chat, peer: nil),
                    onBack: popCurrentConversation
                )
            }
            .task {
                viewModel.start()
            }
        }
    }

    private func popCurrentConversation() {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    private func openPendingConversation() {
        if let user = pendingDirectUser {
            pendingDirectUser = nil
            path.append(user)
        } else if let chat = pendingGroupChat {
            pendingGroupChat = nil
            path.append(chat)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "bubble.left")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("Пока нет чатов")
                .font(.title3.weight(.semibold))
            Text("Найдите пользователя и начните первый зашифрованный разговор.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Новый чат") {
                showsNewChat = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var chatList: some View {
        List {
            ForEach(viewModel.state.chats) { chat in
                Button {
                    path.append(chat)
                } label: {
                    ChatRow(chat: chat)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        viewModel.toggleMute(chat)
                    } label: {
                        Label(chat.notificationsMuted ? "Звук" : "Без звука", systemImage: chat.notificationsMuted ? "bell" : "bell.slash")
                    }
                    .tint(.orange)
                }
            }
        }
        .listStyle(.plain)
    }
}

private struct ChatRow: View {
    let chat: Chat

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: 48, height: 48)
                .overlay {
                    Text(initials)
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(chat.displayTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    if let date = chat.lastMessageAt {
                        Text(date, style: .time)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    if chat.notificationsMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(chat.lastMessagePreview ?? "Нет сообщений")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if chat.unreadCount > 0 {
                        Text("\(chat.unreadCount)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var initials: String {
        let words = chat.displayTitle.split(separator: " ")
        let letters = words.prefix(2).compactMap { $0.first }.map(String.init)
        return letters.isEmpty ? "?" : letters.joined().uppercased()
    }
}
