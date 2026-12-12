import Foundation

final class PrivacyAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func export() async throws -> Data {
        try await http.getData("/me/export")
    }
}
