import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class HTTPClient: @unchecked Sendable {
    typealias RefreshHandler = @Sendable () async throws -> Bool

    private let session: URLSession
    private let baseURLProvider: @Sendable () -> URL
    private let tokenStore: SessionStore
    private let refreshCookieStore: RefreshCookieStore?
    var refreshHandler: RefreshHandler?
    var authenticationFailureHandler: (@Sendable () async -> Void)?

    init(
        baseURLProvider: @escaping @Sendable () -> URL,
        tokenStore: SessionStore,
        session: URLSession? = nil,
        refreshCookieStore: RefreshCookieStore? = nil
    ) {
        self.baseURLProvider = baseURLProvider
        self.tokenStore = tokenStore
        self.refreshCookieStore = refreshCookieStore
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 25
            configuration.timeoutIntervalForResource = 60
            configuration.httpCookieStorage = nil
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpShouldSetCookies = false
            self.session = URLSession(configuration: configuration)
        }
        migrateLegacySharedCookies()
    }

    func clearCookies() {
        refreshCookieStore?.clear()
        guard let host = baseURLProvider().host?.lowercased() else { return }
        let sharedStorage = HTTPCookieStorage.shared
        for cookie in sharedStorage.cookies ?? [] where cookie.name == RefreshCookieStore.cookieName {
            let cookieDomain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if cookieDomain == host || host.hasSuffix("." + cookieDomain) {
                sharedStorage.deleteCookie(cookie)
            }
        }
    }

    func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = [], requiresAuth: Bool = true) async throws -> Response {
        try await send(path: path, method: "GET", query: query, body: nil, requiresAuth: requiresAuth, isRetry: false)
    }

    func post<Body: Encodable, Response: Decodable>(_ path: String, body: Body, requiresAuth: Bool = true) async throws -> Response {
        try await send(path: path, method: "POST", query: [], body: body, requiresAuth: requiresAuth, isRetry: false)
    }

    func post<Response: Decodable>(_ path: String, requiresAuth: Bool = true) async throws -> Response {
        try await send(path: path, method: "POST", query: [], body: nil, requiresAuth: requiresAuth, isRetry: false)
    }

    func put<Body: Encodable, Response: Decodable>(_ path: String, body: Body, requiresAuth: Bool = true) async throws -> Response {
        try await send(path: path, method: "PUT", query: [], body: body, requiresAuth: requiresAuth, isRetry: false)
    }

    func patch<Body: Encodable, Response: Decodable>(_ path: String, body: Body, requiresAuth: Bool = true) async throws -> Response {
        try await send(path: path, method: "PATCH", query: [], body: body, requiresAuth: requiresAuth, isRetry: false)
    }

    func delete<Response: Decodable>(_ path: String, requiresAuth: Bool = true) async throws -> Response {
        try await send(path: path, method: "DELETE", query: [], body: nil, requiresAuth: requiresAuth, isRetry: false)
    }

    func postVoid<Body: Encodable>(_ path: String, body: Body, requiresAuth: Bool = true) async throws {
        try await sendVoid(path: path, method: "POST", body: body, requiresAuth: requiresAuth, isRetry: false)
    }

    func postVoid(_ path: String, requiresAuth: Bool = true) async throws {
        try await sendVoid(path: path, method: "POST", body: nil, requiresAuth: requiresAuth, isRetry: false)
    }

    func patchVoid<Body: Encodable>(_ path: String, body: Body, requiresAuth: Bool = true) async throws {
        try await sendVoid(path: path, method: "PATCH", body: body, requiresAuth: requiresAuth, isRetry: false)
    }

    func deleteVoid(_ path: String, requiresAuth: Bool = true) async throws {
        try await sendVoid(path: path, method: "DELETE", body: nil, requiresAuth: requiresAuth, isRetry: false)
    }

    func getData(_ path: String, query: [URLQueryItem] = [], accept: String = "application/json",
                 requiresAuth: Bool = true) async throws -> Data {
        try await sendData(path: path, method: "GET", query: query, body: nil, contentType: nil,
                           accept: accept, requiresAuth: requiresAuth, isRetry: false)
    }

    func postMultipart(_ path: String, body: Data, boundary: String) async throws -> Data {
        try await sendData(path: path, method: "POST", query: [], body: body,
                           contentType: "multipart/form-data; boundary=\(boundary)",
                           accept: "application/json", requiresAuth: true, isRetry: false)
    }

    private func sendData(path: String, method: String, query: [URLQueryItem], body: Data?,
                          contentType: String?, accept: String, requiresAuth: Bool, isRetry: Bool) async throws -> Data {
        do {
            let result = try await perform(path: path, method: method, query: query, body: nil,
                                                     requiresAuth: requiresAuth, rawBody: body,
                                                     contentType: contentType, accept: accept)
            let (data, response) = (result.data, result.response)
            if response.statusCode == 401 {
                let code = errorCode(in: data)
                if requiresAuth, code == "TOKEN_EXPIRED", !isRetry,
                   let refreshHandler, try await refreshHandler() {
                    return try await sendData(path: path, method: method, query: query, body: body,
                                              contentType: contentType, accept: accept,
                                              requiresAuth: requiresAuth, isRetry: true)
                }
                if requiresAuth, isSessionFailure(code) {
                    await notifyAuthenticationFailure(sessionVersion: result.sessionVersion)
                }
            }
            if requiresAuth, response.statusCode == 403, errorCode(in: data) == "ACCOUNT_BLOCKED" {
                await notifyAuthenticationFailure(sessionVersion: result.sessionVersion)
            }
            try validate(data: data, response: response)
            return data
        } catch {
            throw normalizedError(error)
        }
    }

    private func send<Response: Decodable>(
        path: String,
        method: String,
        query: [URLQueryItem],
        body: (any Encodable)?,
        requiresAuth: Bool,
        isRetry: Bool
    ) async throws -> Response {
        do {
            let result = try await perform(path: path, method: method, query: query, body: body, requiresAuth: requiresAuth)
            let (data, response) = (result.data, result.response)
            if response.statusCode == 401 {
                let code = errorCode(in: data)
                if requiresAuth, code == "TOKEN_EXPIRED", !isRetry, let refreshHandler {
                    let refreshed = try await refreshHandler()
                    if refreshed {
                        return try await send(path: path, method: method, query: query, body: body, requiresAuth: requiresAuth, isRetry: true)
                    }
                }
                if (requiresAuth || path == "/auth/refresh") && isSessionFailure(code) {
                    await notifyAuthenticationFailure(sessionVersion: result.sessionVersion)
                }
            }
            if (requiresAuth || path == "/auth/refresh"), response.statusCode == 403,
               errorCode(in: data) == "ACCOUNT_BLOCKED" {
                await notifyAuthenticationFailure(sessionVersion: result.sessionVersion)
            }
            try validate(data: data, response: response)
            if data.isEmpty {
                if Response.self == EmptyResponseDTO.self, let empty = EmptyResponseDTO() as? Response {
                    return empty
                }
                throw AppError.invalidResponse
            }
            return try JSONDecoder.amini.decode(Response.self, from: data)
        } catch {
            throw normalizedError(error)
        }
    }

    private func sendVoid(
        path: String,
        method: String,
        body: (any Encodable)?,
        requiresAuth: Bool,
        isRetry: Bool
    ) async throws {
        do {
            let result = try await perform(path: path, method: method, query: [], body: body, requiresAuth: requiresAuth)
            let (data, response) = (result.data, result.response)
            if response.statusCode == 401 {
                let code = errorCode(in: data)
                if requiresAuth, code == "TOKEN_EXPIRED", !isRetry, let refreshHandler {
                    let refreshed = try await refreshHandler()
                    if refreshed {
                        try await sendVoid(path: path, method: method, body: body, requiresAuth: requiresAuth, isRetry: true)
                        return
                    }
                }
                if (requiresAuth || path == "/auth/refresh") && isSessionFailure(code) {
                    await notifyAuthenticationFailure(sessionVersion: result.sessionVersion)
                }
            }
            if (requiresAuth || path == "/auth/refresh"), response.statusCode == 403,
               errorCode(in: data) == "ACCOUNT_BLOCKED" {
                await notifyAuthenticationFailure(sessionVersion: result.sessionVersion)
            }
            try validate(data: data, response: response)
        } catch {
            throw normalizedError(error)
        }
    }

    private func perform(
        path: String,
        method: String,
        query: [URLQueryItem],
        body: (any Encodable)?,
        requiresAuth: Bool,
        rawBody: Data? = nil,
        contentType: String? = nil,
        accept: String = "application/json"
    ) async throws -> (data: Data, response: HTTPURLResponse, sessionVersion: Int) {
        let baseURL = baseURLProvider()
        let serverKey = ServerConfigurationStore.canonicalServerString(for: baseURL)
        let url = try makeURL(path: path, query: query, baseURL: baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONEncoder.amini.encode(AnyEncodable(body))
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let rawBody {
            request.httpBody = rawBody
            if let contentType {
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
        }
        if path == "/auth/refresh", let cookieHeader = refreshCookieStore?.cookieHeader(for: url, server: serverKey) {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        var sessionVersion = await tokenStore.sessionLifecycleVersion()
        if requiresAuth {
            var token = await tokenStore.accessToken()
            if (token?.isEmpty != false), let refreshHandler, try await refreshHandler() {
                token = await tokenStore.accessToken()
                sessionVersion = await tokenStore.sessionLifecycleVersion()
            }
            guard let token, !token.isEmpty else {
                throw AppError.missingAccessToken
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.invalidResponse
        }
        let didCaptureRefreshCookie = try captureRefreshCookie(from: httpResponse, server: serverKey)
        if refreshCookieStore != nil,
           path == "/login" || path == "/auth/refresh",
           (200..<300).contains(httpResponse.statusCode),
           !didCaptureRefreshCookie {
            throw AppError.invalidResponse
        }
        return (data, httpResponse, sessionVersion)
    }

    private func captureRefreshCookie(from response: HTTPURLResponse, server: String) throws -> Bool {
        guard let refreshCookieStore, let url = response.url else { return false }
        var headerFields: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String else { continue }
            let normalizedName = name.caseInsensitiveCompare("Set-Cookie") == .orderedSame ? "Set-Cookie" : name
            let stringValue: String?
            if let string = value as? String {
                stringValue = string
            } else if let values = value as? [String] {
                stringValue = values.joined(separator: "\n")
            } else {
                stringValue = nil
            }
            guard let stringValue else { continue }
            if let existing = headerFields[normalizedName] {
                headerFields[normalizedName] = existing + "\n" + stringValue
            } else {
                headerFields[normalizedName] = stringValue
            }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        guard let cookie = cookies.first(where: { $0.name == RefreshCookieStore.cookieName }) else { return false }
        if cookie.value.isEmpty || (cookie.expiresDate?.timeIntervalSinceNow ?? 0) <= 0 {
            refreshCookieStore.clear(server: server)
            return false
        }
        let snapshot = RefreshCookieSnapshot(
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path,
            expiresAt: cookie.expiresDate,
            secure: cookie.isSecure
        )
        try refreshCookieStore.save(snapshot, for: url, server: server)
        return true
    }

    private func migrateLegacySharedCookies() {
        guard let refreshCookieStore, let host = baseURLProvider().host?.lowercased() else { return }
        let baseURL = baseURLProvider()
        let sharedStorage = HTTPCookieStorage.shared
        for cookie in sharedStorage.cookies ?? [] where cookie.name == RefreshCookieStore.cookieName {
            let cookieDomain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard cookieDomain == host || host.hasSuffix("." + cookieDomain) else { continue }
            if !cookie.value.isEmpty, (cookie.expiresDate?.timeIntervalSinceNow ?? 0) > 0 {
                let snapshot = RefreshCookieSnapshot(
                    value: cookie.value,
                    domain: cookie.domain,
                    path: cookie.path,
                    expiresAt: cookie.expiresDate,
                    secure: cookie.isSecure
                )
                let server = ServerConfigurationStore.canonicalServerString(for: baseURL)
                guard (try? refreshCookieStore.save(snapshot, for: baseURL, server: server)) != nil else { continue }
            }
            sharedStorage.deleteCookie(cookie)
        }
    }

    private func notifyAuthenticationFailure(sessionVersion: Int) async {
        guard await tokenStore.sessionLifecycleVersion() == sessionVersion else { return }
        await authenticationFailureHandler?()
    }

    private func normalizedError(_ error: Error) -> Error {
        if error is APIError || error is AppError {
            return error
        }
        if let decodingError = error as? DecodingError {
            AppLogger.networkError("Response decoding failed: \(decodingError.localizedDescription)")
            return AppError.invalidResponse
        }
        if let urlError = error as? URLError {
            AppLogger.networkError("URL error: \(urlError.code.rawValue)")
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return AppError.networkUnavailable
            default:
                return urlError
            }
        }
        AppLogger.networkError("Request failed: \(error.localizedDescription)")
        return error
    }

    private func errorCode(in data: Data) -> String? {
        try? JSONDecoder.amini.decode(APIErrorResponseDTO.self, from: data).error.code
    }

    private func isSessionFailure(_ code: String?) -> Bool {
        guard let code else { return false }
        return ["TOKEN_MISSING", "TOKEN_INVALID", "TOKEN_EXPIRED", "REFRESH_EXPIRED", "TOKEN_REUSED"].contains(code)
    }

    private func validate(data: Data, response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        if let decoded = try? JSONDecoder.amini.decode(APIErrorResponseDTO.self, from: data) {
            throw APIError(
                statusCode: response.statusCode,
                code: decoded.error.code,
                message: decoded.error.message,
                requestID: decoded.error.request_id ?? response.value(forHTTPHeaderField: "X-Request-Id"),
                details: decoded.error.details
            )
        }
        throw APIError(
            statusCode: response.statusCode,
            code: "HTTP_\(response.statusCode)",
            message: HTTPURLResponse.localizedString(forStatusCode: response.statusCode),
            requestID: response.value(forHTTPHeaderField: "X-Request-Id"),
            details: nil
        )
    }

    private func makeURL(path: String, query: [URLQueryItem], baseURL explicitBaseURL: URL? = nil) throws -> URL {
        let baseURL = explicitBaseURL ?? baseURLProvider()
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw AppError.invalidServerURL
        }
        let basePath = components.path
        let normalizedBasePath = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        components.path = normalizedBasePath + normalizedPath
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else { throw AppError.invalidServerURL }
        return url
    }
}
