import Foundation

final class CachedProfileStore: @unchecked Sendable {
    struct Binding: Codable {
        let userID: String?
        let deviceID: String
    }

    private let keychain: KeychainStore
    private let serverStore: ServerConfigurationStore
    var server: String { serverStore.baseURLString }
    private let userKey = "cached-user"
    private let deviceKey = "device-id"
    private let lastUsernameKey = "last-username"

    init(keychain: KeychainStore, serverStore: ServerConfigurationStore) {
        self.keychain = keychain
        self.serverStore = serverStore
        // Migrate the previous installation before the login screen can switch servers.
        if let name = loadLastUsername(), let id = loadDeviceID() {
            do {
                if try binding(username: name) == nil {
                    try saveBinding(username: name, userID: loadUser()?.id, deviceID: id)
                }
                clearLastUsername()
            } catch {
                AppLogger.persistenceError("Device binding migration failed")
            }
        }
    }

    private func bindingKey(_ username: String) -> String {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "binding.\(server)|\(name)"
    }

    func binding(username: String) throws -> Binding? {
        guard let data = try keychain.readData(forKey: bindingKey(username)) else { return nil }
        return try JSONDecoder.amini.decode(Binding.self, from: data)
    }

    func saveBinding(username: String, userID: String?, deviceID: String) throws {
        let value = Binding(userID: userID, deviceID: deviceID)
        let data = try JSONEncoder.amini.encode(value)
        let key = bindingKey(username)
        keychain.setData(data, forKey: key)
        guard try keychain.readData(forKey: key) == data else { throw AppError.deviceKeyUnavailable }
    }

    private func trustKey(userID: String, deviceID: String) -> String {
        "trusted.\(server)|\(userID.lowercased())|\(deviceID.lowercased())"
    }

    func trust(fingerprint: String, userID: String, deviceID: String) throws {
        try keychain.pin(Data(fingerprint.utf8), forKey: trustKey(userID: userID, deviceID: deviceID))
    }

    func trustedFingerprint(userID: String, deviceID: String) -> String? {
        keychain.string(forKey: trustKey(userID: userID, deviceID: deviceID))
    }

    func replaceTrustedFingerprint(_ fingerprint: String, userID: String, deviceID: String) throws {
        let key = trustKey(userID: userID, deviceID: deviceID)
        let data = Data(fingerprint.utf8)
        keychain.setData(data, forKey: key)
        guard try keychain.readData(forKey: key) == data else { throw AppError.deviceKeyUnavailable }
    }

    func saveUser(_ user: User) {
        if let data = try? JSONEncoder.amini.encode(user),
           let string = String(data: data, encoding: .utf8) {
            keychain.setString(string, forKey: userKey)
        }
    }

    func loadUser() -> User? {
        guard let string = keychain.string(forKey: userKey),
              let data = string.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder.amini.decode(User.self, from: data)
    }

    func loadLastUsername() -> String? {
        keychain.string(forKey: lastUsernameKey)
    }

    func saveDeviceID(_ deviceID: String) {
        keychain.setString(deviceID, forKey: deviceKey)
    }

    func loadDeviceID() -> String? {
        keychain.string(forKey: deviceKey)
    }

    func clearSessionMetadata() {
        keychain.removeValue(forKey: userKey)
        keychain.removeValue(forKey: deviceKey)
    }

    func clearDeviceMetadata(username: String) {
        keychain.removeValue(forKey: deviceKey)
        keychain.removeValue(forKey: bindingKey(username))
    }

    func clearLastUsername() {
        keychain.removeValue(forKey: lastUsernameKey)
    }
}
