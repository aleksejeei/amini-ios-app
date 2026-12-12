import Foundation

final class RecoveryAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) { self.http = http }

    func backups() async throws -> KeyBackupsResponseDTO {
        try await http.get("/me/key-backups")
    }

    func saveBackup(deviceID: String, encryptedBlob: String) async throws -> KeyBackupDTO {
        try await http.put("/devices/\(deviceID)/key-backup",
                           body: KeyBackupRequestDTO(encrypted_blob: encryptedBlob))
    }

    func deleteBackup(deviceID: String) async throws {
        try await http.deleteVoid("/devices/\(deviceID)/key-backup")
    }

    func page(sourceID: String, afterSeq: Int64, limit: Int = 100) async throws -> RecoveryPageDTO {
        guard UUID(uuidString: sourceID) != nil, afterSeq >= 0,
              (1...100).contains(limit) else { throw AppError.invalidResponse }
        return try await http.get("/history/recovery", query: [
            URLQueryItem(name: "source_device_id", value: sourceID),
            URLQueryItem(name: "after_seq", value: String(afterSeq)),
            URLQueryItem(name: "limit", value: String(limit))
        ])
    }

    func restore(_ request: RestoreKeysRequestDTO) async throws -> RestoreKeysResponseDTO {
        guard (1...100).contains(request.keys.count) else { throw AppError.invalidResponse }
        return try await http.post("/history/recovery", body: request)
    }
}
