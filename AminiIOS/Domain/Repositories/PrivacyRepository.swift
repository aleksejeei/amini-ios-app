import Foundation

protocol PrivacyRepository: Sendable {
    func exportToTemporaryFile() async throws -> URL
}
