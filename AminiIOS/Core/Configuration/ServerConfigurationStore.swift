import Foundation

final class ServerConfigurationStore: @unchecked Sendable {
    static let userDefaultsKey = "amini.server.base_url"
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var baseURL: URL {
        lock.lock()
        let stored = defaults.string(forKey: Self.userDefaultsKey)
        lock.unlock()

        if let stored, let url = URL(string: stored), Self.isValid(url) {
            return Self.canonicalURL(for: url)
        }

        if let bundled = Bundle.main.object(forInfoDictionaryKey: "AminiAPIBaseURL") as? String,
           let url = URL(string: bundled), Self.isValid(url) {
            return Self.canonicalURL(for: url)
        }

        return Self.productionBaseURL()
    }

    var baseURLString: String {
        Self.canonicalString(for: baseURL)
    }

    static func canonicalServerString(for url: URL) -> String {
        canonicalString(for: url)
    }

    func setBaseURL(_ string: String) throws {
        var trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.count > 1, trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed), Self.isValid(url) else {
            throw AppError.invalidServerURL
        }
        lock.lock()
        defaults.set(Self.canonicalString(for: url), forKey: Self.userDefaultsKey)
        lock.unlock()
    }

    private static func productionBaseURL() -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.cdnfolder.ru"
        guard let url = components.url else {
            preconditionFailure("The bundled production server URL must be valid")
        }
        return url
    }

    private static func canonicalURL(for url: URL) -> URL {
        URL(string: canonicalString(for: url)) ?? url
    }

    private static func canonicalString(for url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let scheme = url.scheme?.lowercased()
        components?.scheme = scheme
        components?.host = url.host?.lowercased()
        if (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80) {
            components?.port = nil
        }
        var value = components?.string ?? url.absoluteString
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    static func isValid(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        if scheme == "https" { return true }
        return isLocalHost(host)
    }

    private static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local") {
            return true
        }
        if host.contains(":"), host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 || parts[0] == 127 || (parts[0] == 169 && parts[1] == 254) {
            return true
        }
        if parts[0] == 172, (16...31).contains(parts[1]) {
            return true
        }
        return parts[0] == 192 && parts[1] == 168
    }

    static func webSocketURL(for baseURL: URL) -> URL? {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        if components?.scheme == "https" {
            components?.scheme = "wss"
        } else {
            components?.scheme = "ws"
        }
        let prefix = components?.path ?? ""
        let normalizedPrefix = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
        components?.path = normalizedPrefix + "/ws"
        return components?.url
    }
}
