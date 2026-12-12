import Foundation

final class FileAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func upload(chatID: String, declaredType: String, encrypted: Data) async throws -> FileUploadResponseDTO {
        guard !declaredType.contains("\r"), !declaredType.contains("\n"),
              !chatID.contains("\r"), !chatID.contains("\n") else { throw AppError.invalidResponse }
        let boundary = "amini-\(UUID().uuidString)"
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        for (name, value) in [("chat_id", chatID), ("declared_type", declaredType)] {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"encrypted-blob\"\r\n")
        append("Content-Type: application/octet-stream\r\n\r\n")
        body.append(encrypted)
        append("\r\n--\(boundary)--\r\n")
        let data = try await http.postMultipart("/files", body: body, boundary: boundary)
        return try JSONDecoder.amini.decode(FileUploadResponseDTO.self, from: data)
    }

    func download(fileID: String) async throws -> Data {
        guard UUID(uuidString: fileID) != nil else { throw AppError.invalidResponse }
        return try await http.getData("/files/\(fileID)", accept: "application/octet-stream")
    }
}
