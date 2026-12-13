import Foundation

final class UserAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func searchUsers(query: String, limit: Int = 20, cursor: String? = nil) async throws -> UserSearchResponseDTO {
        guard (1...50).contains(limit), query.count <= 50,
              query.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else {
            throw AppError.invalidResponse
        }
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        if let cursor, !cursor.isEmpty {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        return try await http.get("/users", query: items)
    }

    func userDirectory() async throws -> [UserDTO] {
        var result: [UserDTO] = []
        var cursor: String?
        var visitedCursors = Set<String>()
        repeat {
            let page = try await searchUsers(query: "", limit: 50, cursor: cursor)
            result.append(contentsOf: page.items)
            cursor = page.next_cursor?.isEmpty == false ? page.next_cursor : nil
            if let cursor, !visitedCursors.insert(cursor).inserted { throw AppError.invalidResponse }
        } while cursor != nil
        return result
    }

    func keys(userID: String) async throws -> UserKeysResponseDTO {
        try await http.get("/users/\(userID)/keys")
    }

    func devices() async throws -> DevicesResponseDTO {
        try await http.get("/devices")
    }

    func registerDeviceKey(pubkey: String) async throws -> RegisterDeviceKeyResponseDTO {
        try await http.post("/devices", body: RegisterDeviceKeyRequestDTO(pubkey: pubkey))
    }

    func renameDevice(deviceID: String, name: String) async throws {
        let _: DeviceDTO = try await http.patch("/devices/\(deviceID)", body: RenameDeviceRequestDTO(name: name))
    }

    func revokeDevice(deviceID: String) async throws {
        try await http.deleteVoid("/devices/\(deviceID)")
    }
}
