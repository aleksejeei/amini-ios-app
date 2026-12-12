import Foundation

final class PrivacyRepositoryImpl: PrivacyRepository, @unchecked Sendable {
    private let api: PrivacyAPI

    init(api: PrivacyAPI) {
        self.api = api
    }

    func exportToTemporaryFile() async throws -> URL {
        let data = try await api.export()
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["exported_at"] is NSNumber,
              object["user"] is [String: Any],
              object["devices"] is [Any],
              object["chats"] is [Any],
              object["messages_sent"] is [Any],
              object["files"] is [Any],
              object["push_subscriptions"] is [Any],
              object["key_backups"] is [Any] else { throw AppError.invalidResponse }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("amini-export-\(UUID().uuidString).json")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}
