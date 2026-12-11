import Foundation

struct User: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let username: String
    let online: Bool
    let createdAt: Date?
}

struct AuthSession: Equatable, Sendable {
    let user: User
    let deviceID: String
    let accessToken: String
    let expiresAt: Date
}
