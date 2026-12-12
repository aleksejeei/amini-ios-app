import Foundation

final class AdminAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func users() async throws -> AdminListDTO<AdminUserDTO> {
        try await http.get("/admin/users")
    }

    func setStatus(userID: String, action: String) async throws {
        guard ["block", "unblock", "delete"].contains(action),
              UUID(uuidString: userID) != nil else { throw AppError.invalidResponse }
        try await http.postVoid("/admin/users/\(userID)/\(action)")
    }

    func audit(filter: AuditFilter) async throws -> AdminListDTO<AuditEntryDTO> {
        guard (1...500).contains(filter.limit) else { throw AppError.invalidResponse }
        var query = [URLQueryItem(name: "limit", value: String(filter.limit))]
        let fields = [
            ("actor_user_id", filter.actorUserID), ("event_type", filter.eventType),
            ("object_type", filter.objectType), ("object_id", filter.objectID),
            ("request_id", filter.requestID), ("from", filter.from), ("until", filter.until)
        ]
        for (name, value) in fields {
            if let value, !value.isEmpty { query.append(URLQueryItem(name: name, value: value)) }
        }
        if let beforeSeq = filter.beforeSeq {
            query.append(URLQueryItem(name: "before_seq", value: String(beforeSeq)))
        }
        return try await http.get("/audit", query: query)
    }

    func verify() async throws -> AuditVerificationDTO {
        try await http.get("/audit/verify")
    }

    func metrics() async throws -> String {
        let data = try await http.getData("/admin/metrics", accept: "text/plain")
        guard let text = String(data: data, encoding: .utf8) else { throw AppError.invalidResponse }
        return text
    }
}
