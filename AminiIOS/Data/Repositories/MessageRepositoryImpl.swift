import Foundation

actor MessageRepositoryImpl: MessageRepository {
    typealias DeviceKeyRegistrar = @Sendable () async throws -> Void

    private struct PendingEnvelope: Codable {
        let server: String
        let senderDeviceID: String
        let payload: WSMessagePayloadDTO
    }

    nonisolated let bus = AsyncEventBus<MessageRepositoryEvent>()

    private let chatAPI: ChatAPI
    private let userAPI: UserAPI
    private let realtimeService: RealtimeService
    private let crypto: MessageCrypto
    private let sessionStore: SessionStore
    private let profileStore: CachedProfileStore
    private let messageStore: LocalMessageStore
    private let chatStore: LocalChatStore
    private let syncStateStore: SyncStateStore
    private let deviceKeyRegistrar: DeviceKeyRegistrar

    private var listenerTask: Task<Void, Never>?
    private var correlationToClientMessageID: [String: String] = [:]
    private var retriedClientMessageIDs = Set<String>()
    private var sending = Set<String>()
    private var isSynchronizing = false
    private var realtimeConnected = false

    init(
        chatAPI: ChatAPI,
        userAPI: UserAPI,
        realtimeService: RealtimeService,
        crypto: MessageCrypto,
        sessionStore: SessionStore,
        profileStore: CachedProfileStore,
        messageStore: LocalMessageStore,
        chatStore: LocalChatStore,
        syncStateStore: SyncStateStore,
        deviceKeyRegistrar: @escaping DeviceKeyRegistrar
    ) {
        self.chatAPI = chatAPI
        self.userAPI = userAPI
        self.realtimeService = realtimeService
        self.crypto = crypto
        self.sessionStore = sessionStore
        self.profileStore = profileStore
        self.messageStore = messageStore
        self.chatStore = chatStore
        self.syncStateStore = syncStateStore
        self.deviceKeyRegistrar = deviceKeyRegistrar
    }

    nonisolated func events() -> AsyncStream<MessageRepositoryEvent> {
        bus.stream()
    }

    func isConnected() -> Bool {
        realtimeConnected
    }

    func start() {
        guard listenerTask == nil else { return }
        let stream = realtimeService.events()
        listenerTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                await self.handleRealtimeEvent(event)
            }
        }
    }

    func stop() {
        realtimeConnected = false
        correlationToClientMessageID.removeAll()
        retriedClientMessageIDs.removeAll()
        listenerTask?.cancel()
        listenerTask = nil
    }

    func cachedMessages(chatID: String) async -> [Message] {
        await messageStore.messages(chatID: chatID)
    }

    func history(chatID: String?, recipientID: String?, before: String?, limit: Int) async throws -> [Message] {
        do {
            let response = try await chatAPI.history(chatID: chatID, recipientID: recipientID, before: before, limit: limit)
            for dto in response.items {
                await processMessageDTO(dto)
            }
            if let resolvedChatID = response.items.first?.chatID ?? chatID {
                return await messageStore.messages(chatID: resolvedChatID)
            }
        } catch let error as APIError {
            guard recipientID != nil, error.statusCode == 404 else { throw error }
        }

        if let recipientID, let currentUserID = (await sessionStore.user())?.id {
            return await messageStore.messages(chatID: DirectChatID.make(firstUserID: currentUserID, secondUserID: recipientID))
        }
        return []
    }

    @discardableResult
    func sendText(_ text: String, chatID: String?, recipientID: String?) async throws -> Message {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AppError.operationFailed("Введите сообщение") }
        guard let currentUser = await sessionStore.user() ?? profileStore.loadUser() else { throw AppError.missingSession }
        guard chatID != nil || recipientID != nil else { throw AppError.invalidResponse }

        let storageChatID: String
        if let chatID {
            storageChatID = chatID
        } else if let recipientID {
            storageChatID = DirectChatID.make(firstUserID: currentUser.id, secondUserID: recipientID)
        } else {
            throw AppError.invalidResponse
        }

        let clientMessageID = UUID().uuidString.lowercased()
        let local = Message(
            id: "local-\(clientMessageID)",
            chatID: storageChatID,
            senderID: currentUser.id,
            clientMessageID: clientMessageID,
            seq: nil,
            type: .text,
            text: text,
            createdAt: Date(),
            available: true,
            status: .sending,
            isOutgoing: true,
            recipientID: recipientID?.lowercased(),
            errorMessage: nil
        )
        await messageStore.upsert(local)
        await updateChatPreview(local)
        bus.yield(.messageUpserted(local))

        do {
            try await sendEncrypted(local)
            return local
        } catch {
            if isRetryableSendError(error) {
                return local
            }
            var failed = local
            failed.status = .failed
            failed.errorMessage = error.localizedDescription
            await messageStore.upsert(failed)
            bus.yield(.messageUpserted(failed))
            throw error
        }
    }

    func retryFailed(messageID: String, chatID: String) async throws {
        let messages = await messageStore.messages(chatID: chatID)
        guard var message = messages.first(where: { $0.id == messageID }) else { return }
        message.status = .sending
        message.errorMessage = nil
        retriedClientMessageIDs.remove(message.clientMessageID)
        await messageStore.upsert(message)
        bus.yield(.messageUpserted(message))
        do {
            try await sendEncrypted(message)
        } catch {
            if isRetryableSendError(error) {
                return
            }
            message.status = .failed
            message.errorMessage = error.localizedDescription
            await messageStore.upsert(message)
            bus.yield(.messageUpserted(message))
            throw error
        }
    }

    func markAsRead(chatID: String, upToMessageID: String) async {
        let payload = WSReadPayloadDTO(chat_id: chatID, up_to_message_id: upToMessageID)
        _ = try? await realtimeService.send(type: "read", payload: payload)
    }

    private func handleRealtimeEvent(_ event: RealtimeServiceEvent) async {
        switch event {
        case .connected:
            realtimeConnected = true
            bus.yield(.connectionChanged(true))
            await synchronize()
            await flushOutbox()
        case .disconnected:
            realtimeConnected = false
            bus.yield(.connectionChanged(false))
        case .envelope(let envelope):
            await handleEnvelope(envelope)
        }
    }

    private func handleEnvelope(_ envelope: WebSocketEnvelope) async {
        switch envelope.type {
        case "message", "message_sync":
            if let dto = try? envelope.payload.decode(MessageDTO.self) {
                await processMessageDTO(dto)
            }
        case "message_saved":
            if let payload = try? envelope.payload.decode(WSMessageSavedPayloadDTO.self) {
                await processMessageSaved(payload)
            }
            correlationToClientMessageID.removeValue(forKey: envelope.id)
        case "status_update":
            if let payload = try? envelope.payload.decode(WSStatusUpdatePayloadDTO.self) {
                await processStatusUpdate(payload)
            }
        case "error":
            await processErrorEnvelope(envelope)
        case "unread_update", "group_updated", "device_event":
            bus.yield(.chatInvalidated)
        default:
            break
        }
    }

    private func processMessageDTO(_ dto: MessageDTO) async {
        guard let currentUserID = (await sessionStore.user())?.id ?? profileStore.loadUser()?.id,
              let deviceID = await sessionStore.deviceID() ?? profileStore.loadDeviceID() else { return }
        var message = MessageMapper.metadata(dto, currentUserID: currentUserID)
        if dto.available {
            do {
                guard let data = dto.data, let iv = dto.iv, let key = dto.key else {
                    throw MessageCryptoError.invalidCiphertext
                }
                let context = try MessageContext(chatID: dto.chatID, clientMessageID: dto.clientMessageID,
                                                 senderDeviceID: dto.senderDeviceID)
                let content = try crypto.decrypt(dataBase64: data, ivBase64: iv, wrappedKeyBase64: key,
                                                 deviceID: deviceID, context: context, type: dto.type)
                switch content {
                case .text(let text):
                    message.text = text
                case .unsupported:
                    message.errorMessage = "Неподдерживаемый формат сообщения"
                }
            } catch {
                message.errorMessage = MessageCryptoError.decryptionFailed.localizedDescription
                if !message.isOutgoing {
                    message.status = .unavailable
                }
            }
        } else {
            message.status = .unavailable
        }

        await messageStore.upsert(message)
        if message.isOutgoing, dto.senderDeviceID == deviceID {
            try? await messageStore.removeEnvelope(clientMessageID: dto.clientMessageID)
        }
        await updateChatPreview(message)
        bus.yield(.messageUpserted(message))

        if !message.isOutgoing {
            let ack = WSAckPayloadDTO(message_id: message.id)
            _ = try? await realtimeService.send(type: "ack", payload: ack)
        }
    }

    private func processMessageSaved(_ payload: WSMessageSavedPayloadDTO) async {
        let clientMessageID = payload.client_msg_id.lowercased()
        retriedClientMessageIDs.remove(clientMessageID)
        guard var message = await messageStore.message(clientMessageID: clientMessageID) else {
            bus.yield(.chatInvalidated)
            return
        }
        if message.chatID != payload.chat_id {
            await messageStore.remove(messageID: message.id, chatID: message.chatID)
            message.chatID = payload.chat_id
        }
        message.clientMessageID = clientMessageID
        message.id = payload.message_id
        message.seq = payload.seq
        if let createdAt = Date.fromUnixMilliseconds(payload.created_at) {
            message.createdAt = createdAt
        }
        message.status = MessageMapper.status(payload.status, isOutgoing: message.isOutgoing)
        message.errorMessage = nil
        await messageStore.upsert(message)
        try? await messageStore.removeEnvelope(clientMessageID: clientMessageID)
        bus.yield(.messageUpserted(message))
        bus.yield(.chatInvalidated)
    }

    private func processStatusUpdate(_ payload: WSStatusUpdatePayloadDTO) async {
        let messages = await messageStore.messages(chatID: payload.chat_id)
        guard var message = messages.first(where: { $0.id == payload.message_id }) else { return }
        message.status = MessageMapper.status(payload.status, isOutgoing: message.isOutgoing)
        await messageStore.upsert(message)
        bus.yield(.messageUpserted(message))
        bus.yield(.chatInvalidated)
    }

    private func processErrorEnvelope(_ envelope: WebSocketEnvelope) async {
        guard let clientMessageID = correlationToClientMessageID.removeValue(forKey: envelope.id) else { return }
        let code = envelope.payload["code"]?.stringValue
            ?? envelope.payload["error"]?["code"]?.stringValue
            ?? ""
        let serverMessage = envelope.payload["message"]?.stringValue
            ?? envelope.payload["error"]?["message"]?.stringValue
        var messageText: String
        switch code {
        case "KEY_MISMATCH":
            messageText = "Состав ключей чата изменился. Попробуйте отправить ещё раз."
        case "MESSAGE_REJECTED":
            messageText = "Сервер отклонил сообщение."
        default:
            messageText = serverMessage ?? "Не удалось отправить сообщение"
        }

        if code == "KEY_MISMATCH", !retriedClientMessageIDs.contains(clientMessageID) {
            retriedClientMessageIDs.insert(clientMessageID)
            if let pending = await pendingMessage(clientMessageID: clientMessageID) {
                do {
                    try await messageStore.removeEnvelope(clientMessageID: clientMessageID)
                    try await sendEncrypted(pending)
                    return
                } catch {
                    if isRetryableSendError(error) { return }
                    messageText = error.localizedDescription
                }
            }
        }

        if var failed = await pendingMessage(clientMessageID: clientMessageID) {
            failed.status = .failed
            failed.errorMessage = messageText
            await messageStore.upsert(failed)
            bus.yield(.messageUpserted(failed))
        }
    }

    private func sendEncrypted(_ message: Message) async throws {
        guard sending.insert(message.clientMessageID).inserted else { return }
        defer { sending.remove(message.clientMessageID) }
        guard let session = await sessionStore.currentSession(), session.user.id == message.senderID else {
            throw AppError.missingSession
        }
        let context = try MessageContext(chatID: message.chatID, clientMessageID: message.clientMessageID,
                                         senderDeviceID: session.deviceID)
        let saved = try await messageStore.savedEnvelope(clientMessageID: message.clientMessageID)
        let payload: WSMessagePayloadDTO
        if let saved {
            // A lost confirmation is not permission to generate a different ciphertext.
            let pending = try JSONDecoder.amini.decode(PendingEnvelope.self, from: saved)
            guard pending.server == profileStore.server, pending.senderDeviceID == session.deviceID,
                  pending.payload.client_msg_id == context.clientMessageID else { throw AppError.invalidResponse }
            retriedClientMessageIDs.insert(message.clientMessageID)
            if try await reconcile(pending.payload, context: context, userID: session.user.id) { return }
            payload = pending.payload
        } else {
            payload = try await makePayload(message, context: context)
            let pending = PendingEnvelope(server: profileStore.server, senderDeviceID: session.deviceID, payload: payload)
            let data = try JSONEncoder.amini.encode(pending)
            try await messageStore.saveEnvelope(data, clientMessageID: message.clientMessageID)
        }
        guard await sessionStore.deviceID() == session.deviceID else { throw AppError.missingSession }
        try await transmit(payload)
    }

    private func reconcile(_ payload: WSMessagePayloadDTO, context: MessageContext, userID: String) async throws -> Bool {
        do {
            let page = try await chatAPI.history(chatID: payload.chat_id, recipientID: payload.to, before: nil, limit: 200)
            if let stored = page.items.first(where: {
                $0.senderDeviceID == context.senderDeviceID && $0.clientMessageID == context.clientMessageID
            }) {
                guard stored.chatID == context.chatID, stored.senderID == userID else { throw AppError.invalidResponse }
                await processMessageDTO(stored)
                return true
            }
        } catch let error as APIError where error.statusCode == 404 && payload.to != nil {
            // A new direct chat may not have reached the server yet.
        }
        let keys = try await encryptionKeys(context: context, recipientID: payload.to, currentUserID: userID)
        guard Set(keys.map(\.deviceID)) == Set(payload.keys.map(\.device_id)) else {
            throw AppError.operationFailed("Состав устройств изменился. Проверьте историю перед новой отправкой.")
        }
        return false
    }

    private func makePayload(_ message: Message, context: MessageContext) async throws -> WSMessagePayloadDTO {
        guard let text = message.text else { throw AppError.unsupportedPayload }
        let keys = try await encryptionKeys(context: context, recipientID: message.recipientID, currentUserID: message.senderID)
        let encrypted = try crypto.encryptText(text, context: context, deviceKeys: keys)
        return WSMessagePayloadDTO(
            client_msg_id: context.clientMessageID,
            to: message.recipientID,
            chat_id: message.recipientID == nil ? context.chatID : nil,
            type: "text",
            data: encrypted.dataBase64,
            iv: encrypted.ivBase64,
            keys: encrypted.wrappedKeys.map { WSMessageKeyDTO(device_id: $0.deviceID, key: $0.wrappedKeyBase64) },
            mentions: []
        )
    }

    private func transmit(_ payload: WSMessagePayloadDTO) async throws {
        let correlationID = UUID().uuidString.lowercased()
        let obsoleteCorrelationIDs = correlationToClientMessageID.compactMap { entry -> String? in
            entry.value == payload.client_msg_id ? entry.key : nil
        }
        for existingCorrelationID in obsoleteCorrelationIDs {
            correlationToClientMessageID.removeValue(forKey: existingCorrelationID)
        }
        correlationToClientMessageID[correlationID] = payload.client_msg_id
        do {
            try await realtimeService.send(type: "message", payload: payload, id: correlationID)
        } catch {
            correlationToClientMessageID.removeValue(forKey: correlationID)
            throw error
        }
    }

    private func encryptionKeys(context: MessageContext, recipientID: String?, currentUserID: String) async throws -> [DeviceEncryptionKey] {
        let chatID = context.chatID
        let userIDs: [String]
        if let recipientID {
            guard UUID(uuidString: recipientID) != nil, recipientID != currentUserID,
                  DirectChatID.make(firstUserID: currentUserID, secondUserID: recipientID) == chatID else {
                throw AppError.invalidResponse
            }
            userIDs = [currentUserID, recipientID]
        } else if DirectChatID.isDirectID(chatID) {
            let resolvedRecipientID = try await chatAPI.directPeer(chatID: chatID, currentUserID: currentUserID)
            userIDs = [currentUserID, resolvedRecipientID]
        } else {
            let group = try await chatAPI.group(chatID: chatID)
            guard group.chatID == chatID, group.type == "group", group.memberIDs.contains(currentUserID),
                  group.memberIDs.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw AppError.invalidResponse }
            userIDs = group.memberIDs
        }

        var keys: [DeviceEncryptionKey] = []
        var seen = Set<String>()
        for userID in Set(userIDs).sorted() {
            var response = try await userAPI.keys(userID: userID)
            guard response.user_id == userID else { throw AppError.invalidResponse }
            if userID == currentUserID, !response.devices.contains(where: { $0.device_id == context.senderDeviceID }) {
                try await deviceKeyRegistrar()
                response = try await userAPI.keys(userID: userID)
                guard response.user_id == userID else { throw AppError.invalidResponse }
            }
            guard !response.devices.isEmpty else {
                throw AppError.operationFailed("У участника чата нет устройств с ключом шифрования.")
            }
            for key in response.devices.map(UserMapper.encryptionKey) {
                guard seen.insert(key.deviceID).inserted else { throw MessageCryptoError.invalidKey }
                try key.validate()
                if key.deviceID == context.senderDeviceID {
                    guard userID == currentUserID else { throw MessageCryptoError.invalidKey }
                    try crypto.verifyLocalKey(key)
                }
                try profileStore.trust(fingerprint: key.fingerprint, userID: userID, deviceID: key.deviceID)
                keys.append(key)
            }
        }
        guard seen.contains(context.senderDeviceID) else { throw AppError.deviceKeyUnavailable }
        return keys
    }

    private func isRetryableSendError(_ error: Error) -> Bool {
        if error is URLError { return true }
        guard let appError = error as? AppError else { return false }
        return appError == .offline || appError == .networkUnavailable || appError == .missingSession || appError == .missingAccessToken
    }

    private func updateChatPreview(_ message: Message) async {
        var chats = await chatStore.load()
        if let index = chats.firstIndex(where: { $0.id == message.chatID }) {
            if chats[index].lastMessageAt == nil || message.createdAt >= (chats[index].lastMessageAt ?? .distantPast) {
                chats[index].lastMessagePreview = message.displayText
                chats[index].lastMessageAt = message.createdAt
                await chatStore.save(chats)
            }
            return
        }

        guard DirectChatID.isDirectID(message.chatID) else { return }
        let chat = Chat(
            id: message.chatID,
            kind: .direct,
            peerUserID: message.recipientID,
            createdAt: message.createdAt,
            lastMessagePreview: message.displayText,
            lastMessageAt: message.createdAt
        )
        chats.append(chat)
        await chatStore.save(chats)
    }

    private func pendingMessage(clientMessageID: String) async -> Message? {
        let canonicalID = clientMessageID.lowercased()
        return await messageStore.pendingOutgoingMessages().first(where: { $0.clientMessageID.lowercased() == canonicalID })
    }

    private func synchronize() async {
        guard !isSynchronizing else { return }
        isSynchronizing = true
        defer { isSynchronizing = false }
        guard let deviceID = await sessionStore.deviceID() else { return }

        do {
            var since = syncStateStore.lastSeq(deviceID: deviceID)
            var hasMore = true
            while hasMore {
                let pageStartSeq = since
                let response = try await chatAPI.sync(sinceSeq: since, limit: 200)
                for event in response.events {
                    await processSyncEvent(event)
                    if event.seq > since {
                        since = event.seq
                        syncStateStore.setLastSeq(event.seq, deviceID: deviceID)
                    }
                }
                if response.last_seq > since {
                    since = response.last_seq
                    syncStateStore.setLastSeq(response.last_seq, deviceID: deviceID)
                }
                hasMore = response.has_more
                if hasMore && since == pageStartSeq {
                    AppLogger.networkError("Sync stopped because the server returned a non-progressing page")
                    hasMore = false
                }
            }
            bus.yield(.syncFinished)
        } catch {
            AppLogger.networkError("Sync failed: \(error.localizedDescription)")
        }
    }

    private func processSyncEvent(_ event: SyncEventDTO) async {
        switch event.type {
        case "message", "message_sync":
            if let dto = try? event.payload.decode(MessageDTO.self) {
                await processMessageDTO(dto)
            }
        case "status_update":
            if let payload = try? event.payload.decode(WSStatusUpdatePayloadDTO.self) {
                await processStatusUpdate(payload)
            }
        case "group_updated", "device_event", "unread_update":
            bus.yield(.chatInvalidated)
        default:
            break
        }
    }

    private func flushOutbox() async {
        let pending = await messageStore.pendingOutgoingMessages()
        for var message in pending where message.status == .sending {
            do {
                try await sendEncrypted(message)
            } catch {
                if isRetryableSendError(error) {
                    return
                }
                message.status = .failed
                message.errorMessage = error.localizedDescription
                await messageStore.upsert(message)
                bus.yield(.messageUpserted(message))
            }
        }
    }
}
