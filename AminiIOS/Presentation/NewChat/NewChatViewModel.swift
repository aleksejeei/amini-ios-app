import Foundation
import Combine

@MainActor
final class NewChatViewModel: ObservableObject {
    enum Mode: Equatable {
        case direct
        case group
    }

    struct State: Equatable {
        var query = ""
        var users: [User] = []
        var selectedUserIDs = Set<String>()
        var groupName = ""
        var mode: Mode = .direct
        var isSearching = false
        var isCreatingGroup = false
        var errorMessage: String?
        var createdChat: Chat?
    }

    enum Action {
        case queryChanged(String)
        case modeSelected(Mode)
        case toggleUser(User)
        case groupNameChanged(String)
        case createGroup
    }

    @Published private(set) var state = State()

    private let userRepository: any UserRepository
    private let chatRepository: any ChatRepository
    private var searchTask: Task<Void, Never>?
    private var currentUserID: String?

    init(userRepository: any UserRepository, chatRepository: any ChatRepository) {
        self.userRepository = userRepository
        self.chatRepository = chatRepository
    }

    deinit {
        searchTask?.cancel()
    }

    func start() {
        Task { [weak self] in
            guard let self else { return }
            let user = await self.userRepository.currentUser()
            self.currentUserID = user?.id
        }
        performSearch()
    }

    func send(_ action: Action) {
        switch action {
        case .queryChanged(let query):
            state.query = query
            performSearch()
        case .modeSelected(let mode):
            state.mode = mode
            state.errorMessage = nil
        case .toggleUser(let user):
            if state.selectedUserIDs.contains(user.id) {
                state.selectedUserIDs.remove(user.id)
            } else {
                state.selectedUserIDs.insert(user.id)
            }
        case .groupNameChanged(let name):
            state.groupName = name
        case .createGroup:
            createGroup()
        }
    }

    private func performSearch() {
        searchTask?.cancel()
        let query = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        state.isSearching = true
        searchTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                let result = try await self.userRepository.searchUsers(query: query, limit: 30, cursor: nil)
                guard !Task.isCancelled else { return }
                self.state.users = result.users.filter { $0.id != self.currentUserID }
                self.state.errorMessage = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.state.errorMessage = error.localizedDescription
            }
            self.state.isSearching = false
        }
    }

    private func createGroup() {
        let name = state.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            state.errorMessage = "Введите название группы."
            return
        }
        guard !state.selectedUserIDs.isEmpty else {
            state.errorMessage = "Выберите хотя бы одного участника."
            return
        }
        guard state.selectedUserIDs.count <= 49 else {
            state.errorMessage = "В группе может быть не более 50 участников, включая вас."
            return
        }
        state.isCreatingGroup = true
        state.errorMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.state.isCreatingGroup = false }
            do {
                let chat = try await self.chatRepository.createGroup(name: name, memberIDs: Array(self.state.selectedUserIDs))
                self.state.createdChat = chat
            } catch {
                self.state.errorMessage = error.localizedDescription
            }
        }
    }
}
