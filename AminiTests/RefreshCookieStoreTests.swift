import Foundation
import XCTest
@testable import Amini

final class RefreshCookieStoreTests: XCTestCase {
    func testRefreshCookieRoundTripAndPathMatching() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let snapshot = RefreshCookieSnapshot(
            value: "opaque-refresh-value",
            domain: "example.com",
            path: "/auth/refresh",
            expiresAt: Date().addingTimeInterval(3600),
            secure: true
        )
        let baseURL = try XCTUnwrap(URL(string: "https://example.com"))
        let refreshURL = try XCTUnwrap(URL(string: "https://example.com/auth/refresh"))

        try fixture.store.save(snapshot, for: baseURL)

        XCTAssertEqual(fixture.store.loadSnapshot(), snapshot)
        XCTAssertEqual(fixture.store.cookieHeader(for: refreshURL), "amini_refresh=opaque-refresh-value")
        XCTAssertNil(fixture.store.cookieHeader(for: baseURL))
        let insecureURL = try XCTUnwrap(URL(string: "http://example.com/auth/refresh"))
        XCTAssertNil(fixture.store.cookieHeader(for: insecureURL))
    }

    func testExpiredOrMalformedCookieIsNotStored() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let baseURL = try XCTUnwrap(URL(string: "https://example.com"))
        let expired = RefreshCookieSnapshot(
            value: "expired",
            domain: "example.com",
            path: "/auth/refresh",
            expiresAt: Date().addingTimeInterval(-1),
            secure: true
        )
        XCTAssertThrowsError(try fixture.store.save(expired, for: baseURL))

        let malformed = RefreshCookieSnapshot(
            value: "contains whitespace",
            domain: "example.com",
            path: "/auth/refresh",
            expiresAt: Date().addingTimeInterval(3600),
            secure: true
        )
        XCTAssertThrowsError(try fixture.store.save(malformed, for: baseURL))
        XCTAssertNil(fixture.store.loadSnapshot())
    }

    func testPrefixedBackendPathMatchesCookiePath() throws {
        let fixture = try makeFixture(server: "https://example.com/backend")
        defer { fixture.cleanup() }
        let snapshot = RefreshCookieSnapshot(
            value: "prefixed",
            domain: "example.com",
            path: "/backend/auth/refresh",
            expiresAt: Date().addingTimeInterval(3600),
            secure: true
        )
        let baseURL = try XCTUnwrap(URL(string: "https://example.com/backend"))
        let refreshURL = try XCTUnwrap(URL(string: "https://example.com/backend/auth/refresh"))
        try fixture.store.save(snapshot, for: baseURL)
        XCTAssertEqual(fixture.store.cookieHeader(for: refreshURL), "amini_refresh=prefixed")
    }

    private func makeFixture(server: String = "https://example.com") throws -> (store: RefreshCookieStore, cleanup: () -> Void) {
        let suiteName = "amini-refresh-cookie-tests-\(UUID().uuidString)"
        let service = "amini-refresh-cookie-keychain-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let serverStore = ServerConfigurationStore(defaults: defaults)
        try serverStore.setBaseURL(server)
        let keychain = KeychainStore(service: service)
        let store = RefreshCookieStore(keychain: keychain, serverProvider: { serverStore.baseURLString })
        return (store, {
            store.clear()
            defaults.removePersistentDomain(forName: suiteName)
        })
    }
}
