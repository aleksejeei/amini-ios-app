import Foundation

struct AdminUser: Identifiable, Sendable {
    let id: String
    let username: String
    let status: String
    let role: String
    let createdAt: String
}

struct AuditEntry: Identifiable, Sendable {
    let id: Int64
    let occurredAt: String
    let eventType: String
    let objectType: String
    let objectID: String
    let result: String
    let requestID: String
    let entryHash: String
}

struct AuditFilter: Sendable {
    var actorUserID: String?
    var eventType: String?
    var objectType: String?
    var objectID: String?
    var requestID: String?
    var from: String?
    var until: String?
    var beforeSeq: Int64?
    var limit = 50
}

struct AuditVerification: Sendable {
    let valid: Bool
    let lastSequence: Int64
}
