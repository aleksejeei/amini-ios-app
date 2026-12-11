import Foundation

final class AuthAPI: @unchecked Sendable {
    private let http: HTTPClient

    init(http: HTTPClient) {
        self.http = http
    }

    func register(username: String, password: String) async throws -> UserDTO {
        let request = RegisterRequestDTO(
            username: username,
            password: password,
            consent: ConsentDTO(accepted: true, policy_version: "1.0")
        )
        return try await http.post("/register", body: request, requiresAuth: false)
    }

    func login(username: String, password: String, device: DeviceLoginDTO) async throws -> LoginResponseDTO {
        let request = LoginRequestDTO(username: username, password: password, device: device)
        return try await http.post("/login", body: request, requiresAuth: false)
    }

    func refresh() async throws -> RefreshResponseDTO {
        try await http.post("/auth/refresh", requiresAuth: false)
    }

    func logout() async throws {
        try await http.postVoid("/logout", requiresAuth: true)
    }

    func changePassword(currentPassword: String, newPassword: String) async throws {
        let request = ChangePasswordRequestDTO(current_password: currentPassword, new_password: newPassword)
        try await http.postVoid("/auth/change-password", body: request, requiresAuth: true)
    }

    func deleteAccount() async throws {
        try await http.deleteVoid("/me", requiresAuth: true)
    }
}
