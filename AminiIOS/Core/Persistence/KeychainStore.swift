import Foundation
import Security

final class KeychainStore: @unchecked Sendable {
    private let service: String

    init(service: String = Bundle.main.bundleIdentifier ?? "com.amini.ios") {
        self.service = service
    }

    func string(forKey key: String) -> String? {
        guard let data = data(forKey: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setString(_ value: String, forKey key: String) {
        setData(Data(value.utf8), forKey: key)
    }

    func data(forKey key: String) -> Data? {
        try? readData(forKey: key)
    }

    func readData(forKey key: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw DeviceKeyError.operationFailed("Keychain error \(status)")
        }
        return data
    }

    func pin(_ value: Data, forKey key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            guard try readData(forKey: key) == value else {
                throw DeviceKeyError.operationFailed("Keychain write verification failed")
            }
            return
        }
        guard status == errSecDuplicateItem else {
            throw DeviceKeyError.operationFailed("Keychain error \(status)")
        }
        guard try readData(forKey: key) == value else {
            throw DeviceKeyError.operationFailed("Ключ устройства изменился. Проверьте отпечаток перед отправкой.")
        }
    }

    func setData(_ data: Data, forKey key: String) {
        try? setDataDurably(data, forKey: key)
    }

    func setDataDurably(_ data: Data, forKey key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess {
            guard try readData(forKey: key) == data else {
                throw DeviceKeyError.operationFailed("Keychain write verification failed")
            }
            return
        }
        guard status == errSecItemNotFound else {
            throw DeviceKeyError.operationFailed("Keychain error \(status)")
        }
        var insert = query
        insert.merge(attributes) { _, new in new }
        let insertStatus = SecItemAdd(insert as CFDictionary, nil)
        guard insertStatus == errSecSuccess else {
            throw DeviceKeyError.operationFailed("Keychain error \(insertStatus)")
        }
        guard try readData(forKey: key) == data else {
            throw DeviceKeyError.operationFailed("Keychain write verification failed")
        }
    }

    func removeValue(forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}
