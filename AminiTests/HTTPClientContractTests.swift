import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import Amini

final class HTTPClientContractTests: XCTestCase {
    func testRenameUsesPatchAndDecodesSingleDeviceObject() async throws {
        let (client, _) = await makeClient { request in
            XCTAssertEqual(request.httpMethod, "PATCH")
            XCTAssertEqual(request.url?.path, "/devices/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")
            let json = try XCTUnwrap(ContractURLProtocol.bodyData(from: request))
            XCTAssertEqual(try JSONSerialization.jsonObject(with: json) as? [String: String], ["name": "New name"])
            return (200, Data("""
                {"device_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","user_id":"11111111-1111-4111-8111-111111111111","name":"New name","pubkey":"","fingerprint":"","created_at":1735689600000,"last_seen_at":null,"revoked_at":null,"current":true}
                """.utf8))
        }
        try await UserAPI(http: client).renameDevice(
            deviceID: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", name: "New name"
        )
    }

    func testUserDirectoryFollowsPagination() async throws {
        var cursors: [String?] = []
        let (client, _) = await makeClient { request in
            XCTAssertEqual(request.url?.path, "/users")
            let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            let queryItems = components?.queryItems ?? []
            XCTAssertEqual(queryItems.first(where: { $0.name == "q" })?.value, "")
            XCTAssertEqual(queryItems.first(where: { $0.name == "limit" })?.value, "50")
            let cursor = queryItems.first(where: { $0.name == "cursor" })?.value
            cursors.append(cursor)
            if cursor == nil {
                return (200, Data("""
                    {"items":[{"id":"11111111-1111-4111-8111-111111111111","username":"alex","online":true,"created_at":1735689600000}],"next_cursor":"cursor-1"}
                    """.utf8))
            }
            XCTAssertEqual(cursor, "cursor-1")
            return (200, Data("""
                {"items":[{"id":"22222222-2222-4222-8222-222222222222","username":"bob","online":false,"created_at":1735689600000}],"next_cursor":""}
                """.utf8))
        }

        let users = try await UserAPI(http: client).userDirectory()
        XCTAssertEqual(users.map(\.username), ["alex", "bob"])
        XCTAssertEqual(cursors.count, 2)
        XCTAssertNil(cursors[0])
        XCTAssertEqual(cursors[1], "cursor-1")
    }

    func testUserDirectoryRejectsRepeatedCursor() async throws {
        var requestCount = 0
        let (client, _) = await makeClient { _ in
            requestCount += 1
            return (200, Data("""
                {"items":[],"next_cursor":"cursor-1"}
                """.utf8))
        }

        do {
            _ = try await UserAPI(http: client).userDirectory()
            XCTFail("A non-progressing user directory cursor must fail")
        } catch {
            XCTAssertEqual(error as? AppError, .invalidResponse)
        }
        XCTAssertEqual(requestCount, 2)
    }

    func testMetricsReturnsTextWithoutJSONDecoder() async throws {
        let (client, _) = await makeClient { request in
            XCTAssertEqual(request.url?.path, "/admin/metrics")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/plain")
            return (200, Data("# HELP requests Total requests\nrequests 1\n".utf8))
        }
        let metrics = try await AdminAPI(http: client).metrics()
        XCTAssertTrue(metrics.contains("requests 1"))
    }

    func testErrorEnvelopePreservesStatusCode() async throws {
        let (client, _) = await makeClient { _ in
            (403, Data(#"{"error":{"code":"ACCESS_DENIED","message":"no access","request_id":"req-12345678"}}"#.utf8))
        }
        do {
            let _: DevicesResponseDTO = try await client.get("/devices")
            XCTFail("Request must fail")
        } catch let error as APIError {
            XCTAssertEqual(error.statusCode, 403)
            XCTAssertEqual(error.code, "ACCESS_DENIED")
            XCTAssertEqual(error.requestID, "req-12345678")
        }
    }

    func testIncorrectCurrentPasswordDoesNotRefreshOrSignOut() async throws {
        let (client, _) = await makeClient { request in
            XCTAssertEqual(request.url?.path, "/auth/change-password")
            return (401, Data(#"{"error":{"code":"INVALID_CREDENTIALS","message":"wrong password"}}"#.utf8))
        }
        client.refreshHandler = {
            XCTFail("A rejected password is not an expired access token")
            return false
        }
        client.authenticationFailureHandler = {
            XCTFail("A rejected password must not clear the session")
        }
        do {
            try await AuthAPI(http: client).changePassword(currentPassword: "incorrect", newPassword: "new-password")
            XCTFail("Request must fail")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "INVALID_CREDENTIALS")
        }
    }

    func testExportRequiresDocumentedTopLevelSections() async throws {
        let (client, _) = await makeClient { request in
            XCTAssertEqual(request.url?.path, "/me/export")
            return (200, Data("""
                {"exported_at":1735689600000,"user":{},"devices":[],"chats":[],"messages_sent":[],"files":[],"push_subscriptions":[],"key_backups":[]}
                """.utf8))
        }
        let url = try await PrivacyRepositoryImpl(api: PrivacyAPI(http: client)).exportToTemporaryFile()
        XCTAssertFalse(try Data(contentsOf: url).isEmpty)
        try? FileManager.default.removeItem(at: url)
    }

    func testRefreshCookieIsCapturedInKeychainAndSentBack() async throws {
        let suiteName = "amini-http-cookie-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let serverStore = ServerConfigurationStore(defaults: defaults)
        try serverStore.setBaseURL("https://example.invalid")
        let cookieStore = RefreshCookieStore(
            keychain: KeychainStore(service: "amini-http-cookie-keychain-\(UUID().uuidString)"),
            serverProvider: { serverStore.baseURLString }
        )
        defer { cookieStore.clear() }

        var requestCount = 0
        ContractURLProtocol.handler = { request in
            requestCount += 1
            XCTAssertEqual(request.url?.path, "/auth/refresh")
            if requestCount == 1 {
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                ContractURLProtocol.responseHeaderFields = [
                    "Set-Cookie": "amini_refresh=first-opaque-value; Path=/auth/refresh; Expires=Thu, 01 Jan 2099 00:00:00 GMT; HttpOnly; Secure"
                ]
            } else {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "amini_refresh=first-opaque-value")
                ContractURLProtocol.responseHeaderFields = [
                    "Set-Cookie": "amini_refresh=rotated-opaque-value; Path=/auth/refresh; Expires=Thu, 01 Jan 2099 00:00:00 GMT; HttpOnly; Secure"
                ]
            }
            return (200, Data(#"{"access_token":"new-access","token_type":"Bearer","expires_in":899}"#.utf8))
        }
        defer {
            ContractURLProtocol.handler = nil
            ContractURLProtocol.responseHeaderFields = [:]
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ContractURLProtocol.self]
        let urlSession = URLSession(configuration: configuration)
        let sessionStore = SessionStore()
        let client = HTTPClient(
            baseURLProvider: { URL(string: "https://example.invalid")! },
            tokenStore: sessionStore,
            session: urlSession,
            refreshCookieStore: cookieStore
        )

        _ = try await AuthAPI(http: client).refresh()
        _ = try await AuthAPI(http: client).refresh()

        XCTAssertEqual(requestCount, 2)
        XCTAssertEqual(cookieStore.loadSnapshot()?.value, "rotated-opaque-value")
    }

    private func makeClient(
        handler: @escaping (URLRequest) throws -> (Int, Data)
    ) async -> (HTTPClient, SessionStore) {
        let sessionStore = SessionStore()
        await sessionStore.setSession(AuthSession(
            user: User(id: "11111111-1111-4111-8111-111111111111",
                       username: "alice", online: false, createdAt: nil),
            deviceID: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
            accessToken: "test-only-token", expiresAt: Date().addingTimeInterval(900)
        ))
        ContractURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ContractURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return (HTTPClient(baseURLProvider: { URL(string: "https://example.invalid")! },
                           tokenStore: sessionStore, session: session), sessionStore)
    }
}

private final class ContractURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    static var responseHeaderFields: [String: String] = [:]

    static func bodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let (status, data) = try Self.handler?(request) ?? (500, Data())
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                           httpVersion: "HTTP/1.1", headerFields: Self.responseHeaderFields)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
