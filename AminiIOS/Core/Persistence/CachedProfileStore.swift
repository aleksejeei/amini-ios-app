import Foundation

final class CachedProfileStore: @unchecked Sendable {
    private let keychain: KeychainStore
    private let userKey = "cached-user"
    private let deviceKey = "device-id"
    private let lastUsernameKey = "last-username"
    private let keyRegisteredPrefix = "device-key-registered."

    init(keychain: KeychainStore) {
        self.keychain = keychain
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

    func saveLastUsername(_ username: String) {
        keychain.setString(username, forKey: lastUsernameKey)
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

    func setDeviceKeyRegistered(_ registered: Bool, deviceID: String) {
        if registered {
            keychain.setString("1", forKey: keyRegisteredPrefix + deviceID)
        } else {
            keychain.removeValue(forKey: keyRegisteredPrefix + deviceID)
        }
    }

    func isDeviceKeyRegistered(deviceID: String) -> Bool {
        keychain.string(forKey: keyRegisteredPrefix + deviceID) == "1"
    }

    func clearSessionMetadata() {
        keychain.removeValue(forKey: userKey)
    }

    func clearDeviceMetadata(deviceID: String) {
        keychain.removeValue(forKey: deviceKey)
        keychain.removeValue(forKey: keyRegisteredPrefix + deviceID)
    }

    func clearLastUsername() {
        keychain.removeValue(forKey: lastUsernameKey)
    }
}
