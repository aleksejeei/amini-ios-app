import Foundation

actor MessageRepositoryImpl: MessageRepository {
    typealias DeviceKeyRegistrar = @Sendable (Bool) async throws -> Void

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
            text: trimmed,
            createdAt: Date(),
            available: true,
            status: .sending,
            isOutgoing: true,
            recipientID: recipientID,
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
        if dto.available, let data = dto.data, let iv = dto.iv, let key = dto.key {
            do {
                let content = try crypto.decrypt(dataBase64: data, ivBase64: iv, wrappedKeyBase64: key, deviceID: deviceID)
                switch content {
                case .text(let text):
                    message.text = text
                case .unsupported:
                    message.errorMessage = "Неподдерживаемый формат сообщения"
                }
            } catch {
                message.errorMessage = error.localizedDescription
                if !message.isOutgoing {
                    message.status = .unavailable
                }
            }
        } else if !dto.available {
            message.status = .unavailable
        }

        await messageStore.upsert(message)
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
        let messageText: String
        switch code {
        case "KEY_MISMATCH", "CONFLICT":
            messageText = "Состав ключей чата изменился. Попробуйте отправить ещё раз."
        case "MESSAGE_TOO_LONG":
            messageText = "Сообщение слишком длинное."
        case "MESSAGE_REJECTED":
            messageText = "Сервер отклонил сообщение."
        default:
            messageText = serverMessage ?? "Не удалось отправить сообщение"
        }

        if (code == "KEY_MISMATCH" || code == "CONFLICT"), !retriedClientMessageIDs.contains(clientMessageID) {
            retriedClientMessageIDs.insert(clientMessageID)
            if let pending = await pendingMessage(clientMessageID: clientMessageID) {
                try? await sendEncrypted(pending)
                return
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
        guard let currentUser = await sessionStore.user() ?? profileStore.loadUser(),
              let currentDeviceID = await sessionStore.deviceID() ?? profileStore.loadDeviceID() else {
            throw AppError.missingSession
        }
        try await deviceKeyRegistrar(false)

        var effectiveRecipientID = message.recipientID
        if effectiveRecipientID == nil, DirectChatID.isDirectID(message.chatID) {
            effectiveRecipientID = await resolveDirectRecipientID(chatID: message.chatID, currentUserID: currentUser.id)
            if let effectiveRecipientID {
                var enriched = message
                enriched.recipientID = effectiveRecipientID
                await messageStore.upsert(enriched)
            }
        }

        guard let text = message.text else { throw AppError.unsupportedPayload }
        var keys = try await encryptionKeys(chatID: message.chatID, recipientID: effectiveRecipientID, currentUserID: currentUser.id)
        if !keys.contains(where: { $0.deviceID == currentDeviceID }) {
            try await deviceKeyRegistrar(true)
            keys = try await encryptionKeys(chatID: message.chatID, recipientID: effectiveRecipientID, currentUserID: currentUser.id)
        }
        guard keys.contains(where: { $0.deviceID == currentDeviceID }) else {
            throw AppError.deviceKeyUnavailable
        }
        let encrypted = try crypto.encryptText(text, deviceKeys: keys)
        let payload = WSMessagePayloadDTO(
            client_msg_id: message.clientMessageID,
            to: effectiveRecipientID,
            chat_id: effectiveRecipientID == nil ? message.chatID : nil,
            type: "text",
            data: encrypted.dataBase64,
            iv: encrypted.ivBase64,
            keys: encrypted.wrappedKeys.map { WSMessageKeyDTO(device_id: $0.deviceID, key: $0.wrappedKeyBase64) },
            mentions: []
        )
        let correlationID = UUID().uuidString.lowercased()
        let obsoleteCorrelationIDs = correlationToClientMessageID.compactMap { entry -> String? in
            entry.value == message.clientMessageID ? entry.key : nil
        }
        for existingCorrelationID in obsoleteCorrelationIDs {
            correlationToClientMessageID.removeValue(forKey: existingCorrelationID)
        }
        correlationToClientMessageID[correlationID] = message.clientMessageID
        do {
            try await realtimeService.send(type: "message", payload: payload, id: correlationID)
        } catch {
            correlationToClientMessageID.removeValue(forKey: correlationID)
            throw error
        }
    }

    private func encryptionKeys(chatID: String, recipientID: String?, currentUserID: String) async throws -> [DeviceEncryptionKey] {
        var userIDs: [String] = []
        if let recipientID {
            userIDs = [currentUserID, recipientID]
        } else if DirectChatID.isDirectID(chatID) {
            guard let resolvedRecipientID = await resolveDirectRecipientID(chatID: chatID, currentUserID: currentUserID) else {
                throw AppError.operationFailed("Не удалось определить собеседника. Обновите список чатов и попробуйте ещё раз.")
            }
            userIDs = [currentUserID, resolvedRecipientID]
        } else {
            let group = try await chatAPI.group(chatID: chatID)
            userIDs = ChatMapper.domain(group).memberIDs
            if !userIDs.contains(currentUserID) {
                userIDs.append(currentUserID)
            }
        }
        userIDs = Array(Set(userIDs))
        guard !userIDs.isEmpty else { throw AppError.invalidResponse }

        var keys: [DeviceEncryptionKey] = []
        for userID in userIDs.sorted() {
            let response = try await userAPI.keys(userID: userID)
            keys.append(contentsOf: response.devices.map(UserMapper.encryptionKey))
        }
        return keys
    }

    private func isRetryableSendError(_ error: Error) -> Bool {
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

    private func resolveDirectRecipientID(chatID: String, currentUserID: String) async -> String? {
        if let chat = await chatStore.load().first(where: { $0.id == chatID }) {
            if let peerUserID = chat.peerUserID, peerUserID != currentUserID {
                return peerUserID
            }
            if let createdByID = chat.createdByID, createdByID != currentUserID {
                return createdByID
            }
        }

        let messages = await messageStore.messages(chatID: chatID)
        if let storedRecipientID = messages.compactMap(\.recipientID).first(where: { $0 != currentUserID }) {
            return storedRecipientID
        }
        if let incoming = messages.first(where: { !$0.isOutgoing && $0.senderID != currentUserID }) {
            return incoming.senderID
        }

        var cursor: String?
        var pages = 0
        repeat {
            do {
                let response = try await userAPI.searchUsers(query: "", limit: 50, cursor: cursor)
                if let peer = response.items.first(where: {
                    $0.id != currentUserID && DirectChatID.make(firstUserID: currentUserID, secondUserID: $0.id) == chatID
                }) {
                    return peer.id
                }
                cursor = response.next_cursor?.isEmpty == false ? response.next_cursor : nil
                pages += 1
            } catch {
                return nil
            }
        } while cursor != nil && pages < 5
        return nil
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
        for message in pending {
            do {
                try await sendEncrypted(message)
            } catch {
                if isRetryableSendError(error) {
                    return
                }
            }
        }
    }
}
