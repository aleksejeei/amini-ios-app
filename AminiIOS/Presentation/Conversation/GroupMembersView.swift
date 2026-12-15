import SwiftUI
import Combine

@MainActor
final class GroupMembersViewModel: ObservableObject {
    @Published private(set) var group: GroupDetails?
    @Published private(set) var users: [User] = []
    @Published private(set) var usernames: [String: String] = [:]
    @Published private(set) var currentUserID: String?
    @Published private(set) var busy = false
    @Published private(set) var errorMessage: String?

    let chatID: String
    private let chats: any ChatRepository
    private let people: any UserRepository
    private var searchTask: Task<Void, Never>?

    init(chatID: String, chats: any ChatRepository, people: any UserRepository) {
        self.chatID = chatID
        self.chats = chats
        self.people = people
    }

    deinit {
        searchTask?.cancel()
    }

    var myRole: GroupRole? {
        group?.members.first(where: { $0.userID == currentUserID })?.role
    }

    func load() {
        Task { [weak self] in
            guard let self else { return }
            do {
                self.currentUserID = await self.people.currentUser()?.id
                self.group = try await self.chats.group(chatID: self.chatID)
                let directory = try await self.people.userDirectory()
                self.usernames = Dictionary(uniqueKeysWithValues: directory.map { ($0.id.lowercased(), $0.username) })
                self.errorMessage = nil
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func displayName(for member: GroupMember) -> String {
        guard member.userID != currentUserID else { return "Вы" }
        return usernames[member.userID.lowercased()] ?? member.userID
    }

    func search(_ query: String) {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            do {
                let result = try await self.people.searchUsers(query: query, limit: 50, cursor: nil)
                guard !Task.isCancelled else { return }
                self.users = result.users.filter { $0.id != self.currentUserID && !(self.group?.memberIDs.contains($0.id) ?? false) }
            } catch {
                guard !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func add(_ user: User) {
        perform { try await self.chats.addMember(chatID: self.chatID, userID: user.id, role: .member) }
    }

    func promote(_ member: GroupMember) {
        perform {
            try await self.chats.changeMemberRole(
                chatID: self.chatID, userID: member.userID,
                role: member.role == .admin ? .member : .admin
            )
        }
    }

    func remove(_ member: GroupMember) {
        perform { try await self.chats.removeMember(chatID: self.chatID, userID: member.userID) }
    }

    private func perform(_ operation: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.busy = false }
            do {
                try await operation()
                self.group = try await self.chats.group(chatID: self.chatID)
                self.users.removeAll { self.group?.memberIDs.contains($0.id) ?? false }
                self.errorMessage = nil
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor
struct GroupMembersView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var bottomActionSheetPresenter: BottomActionSheetPresenter
    @StateObject private var model: GroupMembersViewModel
    @State private var query = ""

    init(model: GroupMembersViewModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        NavigationStack {
            List {
                if let group = model.group {
                    Section("Участники") {
                        ForEach(group.members) { member in
                            HStack {
                                Text(model.displayName(for: member))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer()
                                Text(member.role.rawValue)
                                    .foregroundStyle(.secondary)
                                if model.myRole == .owner, member.role != .owner {
                                    Menu {
                                        Button(member.role == .admin ? "Сделать участником" : "Сделать администратором") {
                                            model.promote(member)
                                        }
                                        Button("Исключить", role: .destructive) { confirmRemoval(of: member) }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                    }
                                    .disabled(model.busy)
                                } else if model.myRole == .admin, member.role == .member {
                                    Button("Исключить", role: .destructive) { confirmRemoval(of: member) }
                                        .disabled(model.busy)
                                }
                            }
                        }
                    }
                }
                if model.myRole == .owner || model.myRole == .admin {
                    Section("Добавить участника") {
                        TextField("Начало имени", text: $query)
                            .onChange(of: query) { value in model.search(value) }
                            .onSubmit { model.search(query) }
                        ForEach(model.users) { user in
                            Button(user.username) { model.add(user) }
                                .disabled(model.busy)
                        }
                    }
                }
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Участники группы")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .liquidGlassToolbarButton()
                }
            }
            .task { model.load() }
        }
    }

    private func confirmRemoval(of member: GroupMember) {
        bottomActionSheetPresenter.present(BottomActionSheetModel(
            title: "Исключить участника?",
            message: "\(model.displayName(for: member)) будет удалён из группы.",
            actions: [
                .init("Исключить", role: .destructive) {
                    self.model.remove(member)
                }
            ],
            avoidsBottomDock: false
        ))
    }
}
