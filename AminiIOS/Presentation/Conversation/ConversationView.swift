import SwiftUI

@MainActor
struct ConversationView: View {
    @StateObject private var viewModel: ConversationViewModel

    init(viewModel: ConversationViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = viewModel.state.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.red.opacity(0.85))
            }
            messagesArea
            composer
        }
        .navigationTitle(viewModel.state.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(viewModel.state.title)
                        .font(.headline)
                    if let subtitle = viewModel.state.subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if !viewModel.state.isConnected {
                        Text("соединение…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task {
            viewModel.send(.start)
        }
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.state.messages) { message in
                        MessageBubble(message: message) {
                            viewModel.send(.retry(message))
                        }
                        .id(message.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .overlay {
                if viewModel.state.isLoading && viewModel.state.messages.isEmpty {
                    ProgressView("Загружаем сообщения…")
                } else if viewModel.state.messages.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 42))
                            .foregroundStyle(.secondary)
                        Text("Напишите первое сообщение")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onChange(of: viewModel.state.messages.count) { _ in
                guard let last = viewModel.state.messages.last else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Сообщение", text: Binding(
                get: { viewModel.state.inputText },
                set: { viewModel.send(.inputChanged($0)) }
            ), axis: .vertical)
            .lineLimit(1...5)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20))

            Button {
                viewModel.send(.send)
            } label: {
                Image(systemName: viewModel.state.isSending ? "hourglass" : "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor)
            }
            .disabled(viewModel.state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.state.isSending)
            .accessibilityLabel("Отправить")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private struct MessageBubble: View {
    let message: Message
    let retry: () -> Void

    var body: some View {
        HStack {
            if message.isOutgoing { Spacer(minLength: 40) }
            VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 4) {
                Text(message.displayText)
                    .font(.body)
                    .foregroundStyle(message.isOutgoing ? Color.white : Color.primary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)

                HStack(spacing: 4) {
                    Text(message.createdAt, style: .time)
                        .font(.caption2)
                    if message.isOutgoing {
                        statusView
                    }
                }
                .foregroundStyle(message.isOutgoing ? Color.white.opacity(0.75) : Color.secondary)

                if message.status == .failed {
                    Button("Повторить", action: retry)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.red)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(message.isOutgoing ? Color.accentColor : Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .frame(maxWidth: 290, alignment: message.isOutgoing ? .trailing : .leading)
            if !message.isOutgoing { Spacer(minLength: 40) }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch message.status {
        case .sending:
            Image(systemName: "clock")
        case .sent:
            Image(systemName: "checkmark")
        case .delivered:
            Image(systemName: "checkmark.circle")
        case .read:
            Image(systemName: "checkmark.circle.fill")
        case .failed:
            Image(systemName: "exclamationmark.circle")
        case .received, .unavailable:
            EmptyView()
        }
    }
}
