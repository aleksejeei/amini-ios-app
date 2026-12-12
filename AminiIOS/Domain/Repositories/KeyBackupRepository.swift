import Foundation

protocol KeyBackupRepository: Sendable {
    func backups() async throws -> [KeyBackupInfo]
    func createBackup(password: String) async throws
    func deleteBackup(deviceID: String) async throws
    func restoreHistory(sourceDeviceID: String, password: String) async throws -> Int
}
