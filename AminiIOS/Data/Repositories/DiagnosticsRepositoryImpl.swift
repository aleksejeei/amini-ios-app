import Foundation

final class DiagnosticsRepositoryImpl: DiagnosticsRepository, @unchecked Sendable {
    private let api: DiagnosticsAPI

    init(api: DiagnosticsAPI) { self.api = api }

    func checkServer() async throws -> Bool {
        let health = try await api.checkHealth()
        let ready = try await api.checkReadiness()
        return health && ready
    }
}
