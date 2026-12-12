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
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
