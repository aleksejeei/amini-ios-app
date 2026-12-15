import SwiftUI
import Combine

@MainActor
final class AdminViewModel: ObservableObject {
    @Published private(set) var users: [AdminUser] = []
    @Published private(set) var audit: [AuditEntry] = []
    @Published private(set) var verification: AuditVerification?
    @Published private(set) var metrics: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isWorking = false
    var filter = AuditFilter()

    private let repository: any AdminRepository
    private let currentUserID: String

    init(repository: any AdminRepository, currentUserID: String) {
        self.repository = repository
        self.currentUserID = currentUserID
    }

    func isSelf(_ user: AdminUser) -> Bool { user.id == currentUserID }

    func loadUsers() {
        run { self.users = try await self.repository.users() }
    }

    func loadAudit(older: Bool = false) {
        guard !older || (!audit.isEmpty && audit.count >= filter.limit) else { return }
        run {
            var next = self.filter
            next.beforeSeq = older ? self.audit.last?.id : nil
            let page = try await self.repository.audit(filter: next)
            if older {
                self.audit.append(contentsOf: page.filter { item in !self.audit.contains { $0.id == item.id } })
            } else {
                self.audit = page
            }
        }
    }

    func verify() {
        run { self.verification = try await self.repository.verify() }
    }

    func loadMetrics() {
        run { self.metrics = try await self.repository.metrics() }
    }

    func changeStatus(_ user: AdminUser, action: String) {
        guard !isSelf(user) else { return }
        run {
            try await self.repository.setStatus(userID: user.id, action: action)
            self.users = try await self.repository.users()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isWorking = false }
            do {
                try await work()
                self.errorMessage = nil
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor
struct AdminView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var bottomActionSheetPresenter: BottomActionSheetPresenter
    @StateObject private var model: AdminViewModel
    @State private var eventFilter = ""

    init(model: AdminViewModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        List {
            if let error = model.errorMessage {
                Section { Text(error).foregroundStyle(.red) }
            }
            Section {
                Button("Загрузить пользователей (admin)") { model.loadUsers() }
                    .disabled(model.isWorking)
                ForEach(model.users) { user in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(user.username)
                        Text("\(user.role) · \(user.status) · \(user.id)")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !model.isSelf(user) {
                            Button(role: .destructive) {
                                confirmAction(for: user, action: "delete")
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                            .disabled(model.isWorking)

                            Button {
                                confirmAction(for: user, action: user.status == "blocked" ? "unblock" : "block")
                            } label: {
                                Label(
                                    user.status == "blocked" ? "Разблокировать" : "Заблокировать",
                                    systemImage: user.status == "blocked" ? "lock.open" : "lock"
                                )
                            }
                            .tint(user.status == "blocked" ? .green : .orange)
                            .disabled(model.isWorking)
                        }
                    }
                }
            } header: {
                Text("Пользователи")
            }
            Section {
                TextField("Фильтр event_type", text: $eventFilter)
                Button("Запросить аудит") {
                    model.filter.eventType = eventFilter
                    model.loadAudit()
                }
                .disabled(model.isWorking)
                ForEach(model.audit) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("#\(entry.id) · \(entry.eventType) · \(entry.result)")
                        Text("\(entry.occurredAt) · \(entry.objectType) · \(entry.objectID)")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("request_id: \(entry.requestID)")
                            .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                if !model.audit.isEmpty {
                    Button("Ещё записи") { model.loadAudit(older: true) }
                        .disabled(model.isWorking)
                }
                Button("Проверить цепочку") { model.verify() }
                    .disabled(model.isWorking)
                if let verification = model.verification {
                    Text(verification.valid ? "Цепочка верна до #\(verification.lastSequence)" :
                            "Ошибка цепочки на #\(verification.lastSequence)")
                        .foregroundStyle(verification.valid ? Color.green : Color.red)
                }
            } header: {
                Text("Аудит")
            }
            Section("Метрики") {
                Button("Загрузить метрики") { model.loadMetrics() }
                    .disabled(model.isWorking)
                if let metrics = model.metrics {
                    Text(metrics).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Администрирование")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(LiquidGlassRuntime.usesCustomLiquidGlass)
        .liquidGlassNavigationBar()
        .toolbar {
            if LiquidGlassRuntime.usesCustomLiquidGlass {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .liquidGlassToolbarButton(circular: true)
                    .accessibilityLabel("Назад")
                }
            }
        }
    }

    private func confirmAction(for user: AdminUser, action: String) {
        bottomActionSheetPresenter.present(BottomActionSheetModel(
            title: "Подтвердить действие для \(user.username)?",
            message: action == "delete"
                ? "Удаление аккаунта необратимо."
                : "Изменение статуса отзовёт активные сессии при блокировке.",
            actions: [
                .init("Подтвердить", role: action == "unblock" ? .normal : .destructive) {
                    self.model.changeStatus(user, action: action)
                }
            ]
        ))
    }
}
