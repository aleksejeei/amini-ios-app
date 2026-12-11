import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class HTTPClient: @unchecked Sendable {
    typealias RefreshHandler = @Sendable () async throws -> Bool

    private let session: URLSession
    private let baseURLProvider: @Sendable () -> URL
    private let tokenStore: SessionStore
    var refreshHandler: RefreshHandler?
    var authenticationFailureHandler: (@Sendable () async -> Void)?

    init(
        baseURLProvider: @escaping @Sendable () -> URL,
        tokenStore: SessionStore,
        session: URLSession? = nil
    ) {
        self.baseURLProvider = baseURLProvider
        self.tokenStore = tokenStore
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 25
            configuration.timeoutIntervalForResource = 60
            configuration.httpCookieStorage = HTTPCookieStorage.shared
            configuration.httpCookieAcceptPolicy = .always
            configuration.httpShouldSetCookies = true
            self.session = URLSession(configuration: configuration)
        }
    }

    func clearCookies() {
        guard let cookieStorage = session.configuration.httpCookieStorage,
              let host = baseURLProvider().host?.lowercased() else { return }
        for cookie in cookieStorage.cookies ?? [] {
            let cookieDomain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if cookieDomain == host || host.hasSuffix("." + cookieDomain) {
                cookieStorage.deleteCookie(cookie)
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

    private func send<Response: Decodable>(
        path: String,
        method: String,
        query: [URLQueryItem],
        body: (any Encodable)?,
        requiresAuth: Bool,
        isRetry: Bool
    ) async throws -> Response {
        do {
            let (data, response) = try await perform(path: path, method: method, query: query, body: body, requiresAuth: requiresAuth)
            if response.statusCode == 401 {
                if requiresAuth, !isRetry, let refreshHandler {
                    let refreshed = try await refreshHandler()
                    if refreshed {
                        return try await send(path: path, method: method, query: query, body: body, requiresAuth: requiresAuth, isRetry: true)
                    }
                }
                if requiresAuth || path == "/auth/refresh" {
                    await authenticationFailureHandler?()
                }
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
            let (data, response) = try await perform(path: path, method: method, query: [], body: body, requiresAuth: requiresAuth)
            if response.statusCode == 401 {
                if requiresAuth, !isRetry, let refreshHandler {
                    let refreshed = try await refreshHandler()
                    if refreshed {
                        try await sendVoid(path: path, method: method, body: body, requiresAuth: requiresAuth, isRetry: true)
                        return
                    }
                }
                if requiresAuth || path == "/auth/refresh" {
                    await authenticationFailureHandler?()
                }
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
        requiresAuth: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try makeURL(path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONEncoder.amini.encode(AnyEncodable(body))
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if requiresAuth {
            var token = await tokenStore.accessToken()
            if (token?.isEmpty != false), let refreshHandler, try await refreshHandler() {
                token = await tokenStore.accessToken()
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
        return (data, httpResponse)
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

    private func makeURL(path: String, query: [URLQueryItem]) throws -> URL {
        let baseURL = baseURLProvider()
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
