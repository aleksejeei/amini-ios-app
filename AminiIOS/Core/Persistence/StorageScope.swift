import Foundation
import CryptoKit

struct StorageScope: Sendable {
    let server: String
    let userID: String
    let deviceID: String

    var directoryName: String {
        let identity = Data("\(server)\u{0}\(userID)\u{0}\(deviceID)".utf8)
        return SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    }
}
