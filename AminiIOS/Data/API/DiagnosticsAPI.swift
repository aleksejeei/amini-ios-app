import Foundation

final class DiagnosticsAPI: @unchecked Sendable {
    private struct StatusDTO: Decodable {
        let status: String
    }

    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func checkHealth() async throws -> Bool {
        let response: StatusDTO = try await http.get("/healthz", requiresAuth: false)
        return response.status == "ok"
    }

    func checkReadiness() async throws -> Bool {
        let response: StatusDTO = try await http.get("/readyz", requiresAuth: false)
        return response.status == "ready"
    }
}
