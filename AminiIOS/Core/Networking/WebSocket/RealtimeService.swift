import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct WebSocketEnvelope: Sendable {
    let type: String
    let id: String
    let payload: JSONValue
}

enum RealtimeServiceEvent: Sendable {
    case connected(WSAuthOKPayloadDTO)
    case envelope(WebSocketEnvelope)
    case disconnected(String?)
}

actor RealtimeService {
    typealias TokenProvider = @Sendable () async throws -> String
    typealias IdentityProvider = @Sendable () async -> (userID: String, deviceID: String)?

    nonisolated let bus = AsyncEventBus<RealtimeServiceEvent>()
    private let baseURLProvider: @Sendable () -> URL
    private let accessTokenProvider: TokenProvider
    private let refreshedTokenProvider: TokenProvider
    private let identityProvider: IdentityProvider
    private let session: URLSession

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var shouldRun = false
    private var reconnectAttempt = 0
    private var isConnected = false
    private var pendingPongIDs = Set<String>()
    private var authID: String?
    private var reauthID: String?
    private var authTimeoutTask: Task<Void, Never>?
    private var rateLimitedUntil: Date?
    private var consecutiveAuthCloseCount = 0
    var authenticationFailureHandler: (@Sendable () async -> Void)?

    init(
        baseURLProvider: @escaping @Sendable () -> URL,
        accessTokenProvider: @escaping TokenProvider,
        refreshedTokenProvider: @escaping TokenProvider,
        identityProvider: @escaping IdentityProvider
    ) {
        self.baseURLProvider = baseURLProvider
        self.accessTokenProvider = accessTokenProvider
        self.refreshedTokenProvider = refreshedTokenProvider
        self.identityProvider = identityProvider
        let configuration = URLSessionConfiguration.default
        #if !os(Linux)
        configuration.waitsForConnectivity = true
        #endif
        configuration.timeoutIntervalForResource = 60 * 60
        self.session = URLSession(configuration: configuration)
    }

    nonisolated func events() -> AsyncStream<RealtimeServiceEvent> {
        bus.stream()
    }

    func setAuthenticationFailureHandler(_ handler: @escaping @Sendable () async -> Void) {
        authenticationFailureHandler = handler
    }

    func start() {
        guard !shouldRun else { return }
        shouldRun = true
        reconnectAttempt = 0
        Task { [weak self] in await self?.connect() }
    }

    func stop() {
        shouldRun = false
        isConnected = false
        authID = nil
        reauthID = nil
        authTimeoutTask?.cancel()
        authTimeoutTask = nil
        rateLimitedUntil = nil
        consecutiveAuthCloseCount = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        pingTask?.cancel()
        pingTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
    }

    @discardableResult
    func send<Payload: Encodable>(type: String, payload: Payload, id: String = UUID().uuidString.lowercased()) async throws -> String {
        guard shouldRun, let webSocketTask,
              type == "auth" || isConnected else {
            throw AppError.offline
        }
        let payloadData = try JSONEncoder.amini.encode(payload)
        let payloadObject = try JSONSerialization.jsonObject(with: payloadData)
        let object: [String: Any] = [
            "type": type,
            "id": id,
            "payload": payloadObject
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [])
        guard let string = String(data: data, encoding: .utf8) else {
            throw AppError.invalidResponse
        }
        try await webSocketTask.send(.string(string))
        return id
    }

    private func connect() async {
        guard shouldRun else { return }
        receiveTask?.cancel()
        pingTask?.cancel()
        pingTask = nil
        authTimeoutTask?.cancel()
        authTimeoutTask = nil
        pendingPongIDs.removeAll()
        authID = nil
        reauthID = nil
        isConnected = false
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil

        do {
            let token = try await accessTokenProvider()
            guard shouldRun else { return }
            guard let url = ServerConfigurationStore.webSocketURL(for: baseURLProvider()) else {
                throw AppError.invalidServerURL
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let task = session.webSocketTask(with: request)
            webSocketTask = task
            task.resume()
            startReceiveLoop(task)
            let id = UUID().uuidString.lowercased()
            authID = id
            _ = try await send(type: "auth", payload: WSAuthPayloadDTO(token: token), id: id)
            scheduleAuthTimeout(for: task, id: id)
        } catch {
            AppLogger.realtimeError("WebSocket connect failed: \(error.localizedDescription)")
            handleConnectionLoss(error.localizedDescription)
        }
    }

    private func scheduleAuthTimeout(for task: URLSessionWebSocketTask, id: String) {
        authTimeoutTask?.cancel()
        authTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.failUnansweredAuth(task: task, id: id)
        }
    }

    private func failUnansweredAuth(task: URLSessionWebSocketTask, id: String) {
        guard webSocketTask === task, authID == id || reauthID == id else { return }
        handleConnectionLoss("WebSocket authentication timed out", task: task)
    }

    private func startPingLoop(_ task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                let succeeded = await self.sendApplicationPing(task)
                if !succeeded, !Task.isCancelled {
                    await self.handleConnectionLoss("Ping failed")
                    return
                }
            }
        }
    }

    private func sendApplicationPing(_ task: URLSessionWebSocketTask) async -> Bool {
        guard webSocketTask === task else { return false }
        let pingID = UUID().uuidString.lowercased()
        pendingPongIDs.insert(pingID)
        do {
            _ = try await send(type: "ping", payload: EmptyPayloadDTO(), id: pingID)
        } catch {
            pendingPongIDs.remove(pingID)
            return false
        }

        do {
            try await Task.sleep(nanoseconds: 10_000_000_000)
        } catch {
            pendingPongIDs.remove(pingID)
            return false
        }
        let receivedPong = !pendingPongIDs.contains(pingID)
        pendingPongIDs.remove(pingID)
        return receivedPong && webSocketTask === task
    }

    private func startReceiveLoop(_ task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            guard let self else { return }
            do {
                while !Task.isCancelled {
                    let message = try await task.receive()
                    await self.handleSocketMessage(message, from: task)
                }
            } catch {
                if !Task.isCancelled {
                    let closeCode = task.closeCode.rawValue
                    await self.handleSocketClose(task: task, code: closeCode, reason: error.localizedDescription)
                }
            }
        }
    }

    private func handleSocketClose(task: URLSessionWebSocketTask, code: Int, reason: String) {
        guard webSocketTask === task else { return }
        if code == 4403 {
            stop()
            bus.yield(.disconnected(reason))
            let handler = authenticationFailureHandler
            Task { await handler?() }
        } else if code == 4401 {
            consecutiveAuthCloseCount += 1
            if consecutiveAuthCloseCount >= 2 {
                stop()
                bus.yield(.disconnected(reason))
                let handler = authenticationFailureHandler
                Task { await handler?() }
            } else {
                handleConnectionLoss(reason, task: task)
            }
        } else {
            if code == 4429 {
                rateLimitedUntil = Date().addingTimeInterval(60)
            }
            handleConnectionLoss(reason, task: task)
        }
    }

    private func handleSocketMessage(_ message: URLSessionWebSocketTask.Message, from task: URLSessionWebSocketTask) async {
        guard webSocketTask === task else { return }
        let data: Data?
        switch message {
        case .string(let string):
            data = string.data(using: .utf8)
        case .data(let value):
            data = value
        @unknown default:
            data = nil
        }
        guard let data else { return }

        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = object["type"] as? String,
                  let id = object["id"] as? String else {
                AppLogger.realtimeError("Malformed realtime envelope")
                return
            }
            let payload = JSONValue.fromJSONObject(object["payload"] ?? [String: Any]())
            let envelope = WebSocketEnvelope(type: type, id: id, payload: payload)

            if type == "auth_ok" {
                let wasInitialAuthentication = authID == id
                guard wasInitialAuthentication || reauthID == id else {
                    handleConnectionLoss("Unexpected WebSocket auth response", task: task)
                    return
                }
                guard let auth = try? payload.decode(WSAuthOKPayloadDTO.self) else {
                    handleConnectionLoss("Malformed WebSocket auth response", task: task)
                    return
                }
                guard let identity = await identityProvider(),
                      auth.user_id.lowercased() == identity.userID.lowercased(),
                      auth.device_id.lowercased() == identity.deviceID.lowercased() else {
                    handleSocketClose(task: task, code: 4401, reason: "WebSocket identity mismatch")
                    return
                }
                authTimeoutTask?.cancel()
                authTimeoutTask = nil
                authID = nil
                reauthID = nil
                reconnectAttempt = 0
                rateLimitedUntil = nil
                consecutiveAuthCloseCount = 0
                isConnected = true
                if wasInitialAuthentication {
                    startPingLoop(task)
                    bus.yield(.connected(auth))
                }
            }

            if type == "error", id == authID || id == reauthID {
                handleSocketClose(task: task, code: 4401, reason: "WebSocket authentication rejected")
                return
            }
            if type == "pong" {
                pendingPongIDs.remove(id)
            }

            if type == "token_expiring" {
                Task { [weak self] in await self?.refreshAndReauthenticate(task: task) }
            }

            bus.yield(.envelope(envelope))
        } catch {
            AppLogger.realtimeError("Realtime parse failed: \(error.localizedDescription)")
        }
    }

    private func refreshAndReauthenticate(task: URLSessionWebSocketTask) async {
        guard webSocketTask === task, isConnected, reauthID == nil else { return }
        do {
            let token = try await refreshedTokenProvider()
            guard webSocketTask === task, isConnected, reauthID == nil else { return }
            let id = UUID().uuidString.lowercased()
            reauthID = id
            _ = try await send(type: "reauth", payload: WSAuthPayloadDTO(token: token), id: id)
            scheduleAuthTimeout(for: task, id: id)
        } catch {
            AppLogger.realtimeError("Reauth failed: \(error.localizedDescription)")
            handleConnectionLoss("Reauth failed", task: task)
        }
    }

    private func handleConnectionLoss(_ reason: String?, task: URLSessionWebSocketTask? = nil) {
        if let task, webSocketTask !== task { return }
        let wasConnected = isConnected
        isConnected = false
        authID = nil
        reauthID = nil
        authTimeoutTask?.cancel()
        authTimeoutTask = nil
        pendingPongIDs.removeAll()
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        if wasConnected || shouldRun {
            bus.yield(.disconnected(reason))
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard shouldRun, reconnectTask == nil else { return }
        reconnectAttempt += 1
        let exponent = min(reconnectAttempt - 1, 5)
        let baseDelay = pow(2.0, Double(exponent))
        let jitter = Double.random(in: 0...0.4)
        let delay = max(min(30.0, baseDelay + jitter), rateLimitedUntil?.timeIntervalSinceNow ?? 0)
        reconnectTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            await self.completeReconnect()
        }
    }

    private func completeReconnect() async {
        reconnectTask = nil
        await connect()
    }
}
