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

    nonisolated let bus = AsyncEventBus<RealtimeServiceEvent>()
    private let baseURLProvider: @Sendable () -> URL
    private let accessTokenProvider: TokenProvider
    private let refreshedTokenProvider: TokenProvider
    private let session: URLSession

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var shouldRun = false
    private var reconnectAttempt = 0
    private var isConnected = false
    private var pendingPongIDs = Set<String>()

    init(
        baseURLProvider: @escaping @Sendable () -> URL,
        accessTokenProvider: @escaping TokenProvider,
        refreshedTokenProvider: @escaping TokenProvider
    ) {
        self.baseURLProvider = baseURLProvider
        self.accessTokenProvider = accessTokenProvider
        self.refreshedTokenProvider = refreshedTokenProvider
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

    func start() {
        guard !shouldRun else { return }
        shouldRun = true
        reconnectAttempt = 0
        Task { await connect() }
    }

    func stop() {
        shouldRun = false
        isConnected = false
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
        guard shouldRun, let webSocketTask else { throw AppError.offline }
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
        pendingPongIDs.removeAll()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil

        do {
            let token = try await accessTokenProvider()
            guard let url = ServerConfigurationStore.webSocketURL(for: baseURLProvider()) else {
                throw AppError.invalidServerURL
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let task = session.webSocketTask(with: request)
            webSocketTask = task
            task.resume()
            _ = try await send(type: "auth", payload: WSAuthPayloadDTO(token: token))
            startReceiveLoop(task)
            startPingLoop(task)
        } catch {
            AppLogger.realtimeError("WebSocket connect failed: \(error.localizedDescription)")
            handleConnectionLoss(error.localizedDescription)
        }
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
                    await self.handleSocketMessage(message)
                }
            } catch {
                if !Task.isCancelled {
                    await self.handleConnectionLoss(error.localizedDescription)
                }
            }
        }
    }

    private func handleSocketMessage(_ message: URLSessionWebSocketTask.Message) {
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

            if type == "auth_ok", let auth = try? payload.decode(WSAuthOKPayloadDTO.self) {
                reconnectAttempt = 0
                isConnected = true
                bus.yield(.connected(auth))
            }

            if type == "pong" {
                pendingPongIDs.remove(id)
            }

            if type == "token_expiring" {
                Task { await refreshAndReauthenticate() }
            }

            bus.yield(.envelope(envelope))
        } catch {
            AppLogger.realtimeError("Realtime parse failed: \(error.localizedDescription)")
        }
    }

    private func refreshAndReauthenticate() async {
        do {
            let token = try await refreshedTokenProvider()
            _ = try await send(type: "reauth", payload: WSAuthPayloadDTO(token: token))
        } catch {
            AppLogger.realtimeError("Reauth failed: \(error.localizedDescription)")
        }
    }

    private func handleConnectionLoss(_ reason: String?) {
        let wasConnected = isConnected
        isConnected = false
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
        let delay = min(30.0, baseDelay + jitter)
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
