import Foundation

struct KeyBackupInfo: Identifiable, Equatable, Sendable {
    let deviceID: String
    let createdAt: Date
    let updatedAt: Date

    var id: String { deviceID }
}
