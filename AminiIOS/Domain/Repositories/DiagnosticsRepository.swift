import Foundation

protocol DiagnosticsRepository: Sendable {
    func checkServer() async throws -> Bool
}
