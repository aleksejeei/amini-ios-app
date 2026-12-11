import Foundation

final class SyncStateStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func lastSeq(deviceID: String) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return Int64(defaults.integer(forKey: key(deviceID: deviceID)))
    }

    func setLastSeq(_ seq: Int64, deviceID: String) {
        lock.lock()
        defaults.set(Int(seq), forKey: key(deviceID: deviceID))
        lock.unlock()
    }

    func clear(deviceID: String) {
        lock.lock()
        defaults.removeObject(forKey: key(deviceID: deviceID))
        lock.unlock()
    }

    private func key(deviceID: String) -> String {
        "amini.sync.last_seq.\(deviceID)"
    }
}
