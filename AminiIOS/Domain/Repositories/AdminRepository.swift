import Foundation

protocol AdminRepository: Sendable {
    func users() async throws -> [AdminUser]
    func setStatus(userID: String, action: String) async throws
    func audit(filter: AuditFilter) async throws -> [AuditEntry]
    func verify() async throws -> AuditVerification
    func metrics() async throws -> String
}
