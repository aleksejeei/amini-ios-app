import Foundation

struct RefreshCookieSnapshot: Codable, Equatable, Sendable {
    let value: String
    let domain: String
    let path: String
    let expiresAt: Date?
    let secure: Bool
}

final class RefreshCookieStore: @unchecked Sendable {
    static let cookieName = "amini_refresh"

    private let keychain: KeychainStore
    private let serverProvider: @Sendable () -> String

    init(keychain: KeychainStore, serverProvider: @escaping @Sendable () -> String) {
        self.keychain = keychain
        self.serverProvider = serverProvider
    }

    func cookieHeader(for url: URL, server: String? = nil) -> String? {
        guard let snapshot = loadSnapshot(server: server),
              let host = url.host?.lowercased(),
              Self.domainMatches(host: host, domain: snapshot.domain),
              Self.pathMatches(requestPath: url.path.isEmpty ? "/" : url.path, cookiePath: snapshot.path) else {
            return nil
        }
        if snapshot.secure, url.scheme?.lowercased() != "https" {
            return nil
        }
        return "\(Self.cookieName)=\(snapshot.value)"
    }

    func loadSnapshot(server: String? = nil) -> RefreshCookieSnapshot? {
        let key = storageKey(server: server ?? serverProvider())
        guard let data = try? keychain.readData(forKey: key),
              let snapshot = try? JSONDecoder.amini.decode(RefreshCookieSnapshot.self, from: data),
              isStructurallyValid(snapshot) else {
            return nil
        }
        guard let expiresAt = snapshot.expiresAt, expiresAt.timeIntervalSinceNow > 0 else {
            clear(server: server)
            return nil
        }
        return snapshot
    }

    func save(_ snapshot: RefreshCookieSnapshot, for url: URL, server: String? = nil) throws {
        guard isStructurallyValid(snapshot),
              let host = url.host?.lowercased(),
              Self.domainMatches(host: host, domain: snapshot.domain),
              let expiresAt = snapshot.expiresAt,
              expiresAt.timeIntervalSinceNow > 0 else {
            throw AppError.invalidResponse
        }
        let data = try JSONEncoder.amini.encode(snapshot)
        try keychain.setDataDurably(data, forKey: storageKey(server: server ?? serverProvider()))
    }

    func clear(server: String? = nil) {
        keychain.removeValue(forKey: storageKey(server: server ?? serverProvider()))
    }

    private func storageKey(server: String) -> String {
        "refresh-cookie.\(server)"
    }

    private func isStructurallyValid(_ snapshot: RefreshCookieSnapshot) -> Bool {
        guard !snapshot.value.isEmpty, snapshot.value.count <= 4096,
              !snapshot.domain.isEmpty, snapshot.domain.count <= 253,
              snapshot.path.hasPrefix("/"), snapshot.path.count <= 512 else { return false }
        let forbiddenInValue = CharacterSet.controlCharacters
            .union(.whitespacesAndNewlines)
            .union(CharacterSet(charactersIn: ";,"))
        guard snapshot.value.rangeOfCharacter(from: forbiddenInValue) == nil,
              snapshot.domain.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              snapshot.path.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return false }
        return true
    }

    private static func domainMatches(host: String, domain: String) -> Bool {
        let normalizedDomain = domain.lowercased()
        if normalizedDomain.hasPrefix(".") {
            let suffix = String(normalizedDomain.dropFirst())
            return host == suffix || host.hasSuffix(normalizedDomain)
        }
        return host == normalizedDomain
    }

    private static func pathMatches(requestPath: String, cookiePath: String) -> Bool {
        if requestPath == cookiePath { return true }
        guard requestPath.hasPrefix(cookiePath) else { return false }
        if cookiePath.hasSuffix("/") { return true }
        let index = requestPath.index(requestPath.startIndex, offsetBy: cookiePath.count)
        return requestPath[index] == "/"
    }
}
