import Foundation
import CryptoKit

enum DirectChatID {
    static func make(firstUserID: String, secondUserID: String) -> String {
        let sorted = [firstUserID.lowercased(), secondUserID.lowercased()].sorted()
        let input = sorted.joined(separator: ":")
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isDirectID(_ id: String) -> Bool {
        id.count == 64 && id == id.lowercased() && id.allSatisfy { $0.isHexDigit }
    }
}
