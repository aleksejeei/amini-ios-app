import Foundation

struct Device: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let fingerprint: String?
    let createdAt: Date?
    let revokedAt: Date?

    var isRevoked: Bool { revokedAt != nil }
}
