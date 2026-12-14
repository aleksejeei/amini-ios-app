import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct ConversationView: View {
    @StateObject private var viewModel: ConversationViewModel
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @State private var showsGroupMembers = false
    @State private var showsFilePicker = false
    @State private var showsHistoryFilter = false

    private let onBack: (() -> Void)?

    init(viewModel: ConversationViewModel, onBack: (() -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onBack = onBack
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
            if !viewModel.state.keyTrustChanges.isEmpty {
                keyTrustWarning(viewModel.state.keyTrustChanges)
            }
            messagesArea
            composer
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle(viewModel.state.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(LiquidGlassRuntime.usesCustomLiquidGlass)
        .liquidGlassNavigationBar()
        .toolbar {
            if LiquidGlassRuntime.usesCustomLiquidGlass {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        if let onBack {
                            onBack()
                        } else {
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .liquidGlassToolbarButton(circular: true)
                    .accessibilityLabel("Назад")
                }
            }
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
            if viewModel.groupChatID != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showsGroupMembers = true
                    } label: {
                        Image(systemName: "person.2")
                    }
                    .liquidGlassToolbarButton(circular: true)
                    .accessibilityLabel("Участники")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showsHistoryFilter = true
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .liquidGlassToolbarButton(circular: true)
                .accessibilityLabel("Фильтр истории")
            }
        }
        .sheet(isPresented: $showsHistoryFilter) {
            HistoryFilterView(initial: viewModel.state.historyFilter) { filter in
                viewModel.send(.setHistoryFilter(filter))
                showsHistoryFilter = false
            }
        }
        .sheet(isPresented: $showsGroupMembers) {
            if let chatID = viewModel.groupChatID {
                GroupMembersView(model: container.makeGroupMembersViewModel(chatID: chatID))
            }
        }
        .fileImporter(isPresented: $showsFilePicker, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                viewModel.send(.fileSelected(url))
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.state.downloadedFileURL != nil },
            set: { if !$0 { viewModel.send(.dismissDownload) } }
        )) {
            if let url = viewModel.state.downloadedFileURL {
                AttachmentShareSheet(fileURL: url)
            }
        }
        .task {
            viewModel.send(.start)
        }
    }

    private func keyTrustWarning(_ changes: [KeyTrustChange]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Изменился ключ шифрования", systemImage: "exclamationtriangle.fill")
                .font(.footnote.weight(.semibold))
            Text("Сверьте новый отпечаток с владельцем устройства по независимому каналу. Подтверждайте только при совпадении.")
                .font(.caption)
            ForEach(changes, id: \.self) { change in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Пользователь: \(change.userID)")
                    Text("Устройство: \(change.deviceID)")
                    if let current = change.currentFingerprint {
                        Text("Прежний отпечаток: \(current)")
                    }
                    Text("Новый отпечаток: \(change.newFingerprint)")
                        .textSelection(.enabled)
                }
                .font(.caption2.monospaced())
            }
            Button {
                viewModel.send(.approveKeyTrust)
            } label: {
                HStack {
                    if viewModel.state.isApprovingKeyTrust { ProgressView() }
                    Text("Я сверил отпечаток — доверять")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(viewModel.state.isApprovingKeyTrust)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.orange.opacity(0.16))
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if viewModel.state.nextCursor != nil {
                        ProgressView()
                            .opacity(viewModel.state.isLoadingOlder ? 1 : 0.01)
                            .onAppear { viewModel.send(.loadOlder) }
                    }
                    ForEach(viewModel.state.messages) { message in
                        MessageBubble(message: message, senderName: viewModel.senderDisplayName(for: message)) {
                            viewModel.send(.retry(message))
                        } download: {
                            viewModel.send(.download(message))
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
                guard !viewModel.state.isLoadingOlder else { return }
                guard let last = viewModel.state.messages.last else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                showsFilePicker = true
            } label: {
                Image(systemName: viewModel.state.isUploadingFile ? "hourglass" : "paperclip")
                    .font(.title2)
            }
            .disabled(viewModel.state.isUploadingFile || !viewModel.state.canSendFiles)
            .accessibilityLabel("Прикрепить файл")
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
        .padding(.top, 10)
        .padding(.bottom, BottomEdgeLayout.inset)
        .background(.bar)
    }
}

@MainActor
private struct HistoryFilterView: View {
    @State private var senderID: String
    @State private var type: MessageType?
    @State private var hasFrom: Bool
    @State private var hasUntil: Bool
    @State private var fromDate: Date
    @State private var untilDate: Date
    @State private var errorMessage: String?
    let onApply: (MessageHistoryFilter?) -> Void

    init(initial: MessageHistoryFilter?, onApply: @escaping (MessageHistoryFilter?) -> Void) {
        _senderID = State(initialValue: initial?.senderID ?? "")
        _type = State(initialValue: initial?.type)
        _hasFrom = State(initialValue: initial?.fromMilliseconds != nil)
        _hasUntil = State(initialValue: initial?.untilMilliseconds != nil)
        _fromDate = State(initialValue: initial?.fromMilliseconds.map {
            Date(timeIntervalSince1970: Double($0) / 1000)
        } ?? Date())
        _untilDate = State(initialValue: initial?.untilMilliseconds.map {
            Date(timeIntervalSince1970: Double($0) / 1000)
        } ?? Date())
        self.onApply = onApply
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Тип сообщения", selection: $type) {
                    Text("Все").tag(nil as MessageType?)
                    Text("Текст").tag(MessageType.text as MessageType?)
                    Text("Файлы").tag(MessageType.file as MessageType?)
                }
                TextField("UUID отправителя (необязательно)", text: $senderID)
                    .textInputAutocapitalization(.never)
                Toggle("Начиная с", isOn: $hasFrom)
                if hasFrom {
                    DatePicker("Начало", selection: $fromDate, displayedComponents: [.date, .hourAndMinute])
                }
                Toggle("До", isOn: $hasUntil)
                if hasUntil {
                    DatePicker("Конец", selection: $untilDate, displayedComponents: [.date, .hourAndMinute])
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
                Button(action: { onApply(nil) }, label: { Text("Сбросить фильтр") })
            }
            .navigationTitle("История")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Применить") {
                        let sender = senderID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard sender.isEmpty || UUID(uuidString: sender) != nil else {
                            errorMessage = "Введите UUID отправителя."
                            return
                        }
                        guard !hasFrom || !hasUntil || fromDate <= untilDate else {
                            errorMessage = "Начало не может быть позже конца."
                            return
                        }
                        let filter = MessageHistoryFilter(
                            senderID: sender.isEmpty ? nil : sender.lowercased(),
                            type: type,
                            fromMilliseconds: hasFrom ? fromDate.unixMilliseconds : nil,
                            untilMilliseconds: hasUntil ? untilDate.unixMilliseconds : nil
                        )
                        if filter.senderID == nil && filter.type == nil &&
                            filter.fromMilliseconds == nil && filter.untilMilliseconds == nil {
                            onApply(nil)
                        } else {
                            onApply(filter)
                        }
                    }
                    .liquidGlassToolbarButton()
                }
            }
        }
    }
}

private struct MessageBubble: View {
    let message: Message
    let senderName: String?
    let retry: () -> Void
    let download: () -> Void

    var body: some View {
        HStack {
            if message.isOutgoing { Spacer(minLength: 40) }
            VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 4) {
                if let senderName {
                    Text(senderName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Text(message.displayText)
                    .font(.body)
                    .foregroundStyle(message.isOutgoing ? Color.white : Color.primary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                if message.attachment != nil {
                    Button("Скачать и проверить файл", action: download)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(message.isOutgoing ? Color.white : Color.accentColor)
                }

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

private struct AttachmentShareSheet: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
