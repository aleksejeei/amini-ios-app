import Foundation
import OSLog

enum AppLogger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.amini.ios"
    private static let network = Logger(subsystem: subsystem, category: "network")
    private static let realtime = Logger(subsystem: subsystem, category: "realtime")
    private static let crypto = Logger(subsystem: subsystem, category: "crypto")
    private static let persistence = Logger(subsystem: subsystem, category: "persistence")

    static func networkError(_ message: String) {
        network.error("\(message, privacy: .public)")
    }

    static func networkDebug(_ message: String) {
        network.debug("\(message, privacy: .public)")
    }

    static func realtimeError(_ message: String) {
        realtime.error("\(message, privacy: .public)")
    }

    static func realtimeDebug(_ message: String) {
        realtime.debug("\(message, privacy: .public)")
    }

    static func cryptoError(_ message: String) {
        crypto.error("\(message, privacy: .public)")
    }

    static func persistenceError(_ message: String) {
        persistence.error("\(message, privacy: .public)")
    }
}
