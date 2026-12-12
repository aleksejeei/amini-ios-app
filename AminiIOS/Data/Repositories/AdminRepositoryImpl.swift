import Foundation

final class AdminRepositoryImpl: AdminRepository, @unchecked Sendable {
    private let api: AdminAPI

    init(api: AdminAPI) {
        self.api = api
    }

    func users() async throws -> [AdminUser] {
        let response = try await api.users()
        return response.items.map {
            AdminUser(id: $0.ID, username: $0.Username, status: $0.Status,
                      role: $0.Role, createdAt: $0.CreatedAt)
        }
    }

    func setStatus(userID: String, action: String) async throws {
        try await api.setStatus(userID: userID, action: action)
    }

    func audit(filter: AuditFilter) async throws -> [AuditEntry] {
        let result = try await api.audit(filter: filter)
        return result.items.map {
            AuditEntry(id: $0.Sequence, occurredAt: $0.OccurredAt,
                       eventType: $0.EventType, objectType: $0.ObjectType,
                       objectID: $0.ObjectID, result: $0.Result,
                       requestID: $0.RequestID, entryHash: $0.EntryHash)
        }
    }

    func verify() async throws -> AuditVerification {
        let result = try await api.verify()
        return AuditVerification(valid: result.valid, lastSequence: result.last_sequence)
    }

    func metrics() async throws -> String {
        try await api.metrics()
    }
}
