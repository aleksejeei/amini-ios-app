import Foundation

final class SyncStateStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func lastSeq(server: String, userID: String, deviceID: String) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return Int64(defaults.integer(forKey: key(server: server, userID: userID, deviceID: deviceID)))
    }

    func setLastSeq(_ seq: Int64, server: String, userID: String, deviceID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(NSNumber(value: seq), forKey: key(server: server, userID: userID, deviceID: deviceID))
        guard defaults.synchronize() else { throw AppError.operationFailed("Не удалось сохранить позицию синхронизации.") }
    }

    func clear(server: String, userID: String, deviceID: String) {
        lock.lock()
        defaults.removeObject(forKey: key(server: server, userID: userID, deviceID: deviceID))
        lock.unlock()
    }

    private func key(server: String, userID: String, deviceID: String) -> String {
        "amini.sync.v2.\(server)|\(userID)|\(deviceID)"
    }
}
