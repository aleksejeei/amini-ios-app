import Foundation

actor MessageRepositoryImpl: MessageRepository {
    typealias DeviceKeyRegistrar = @Sendable () async throws -> Void

    private struct PendingEnvelope: Codable {
        let server: String
        let senderDeviceID: String
        let payload: WSMessagePayloadDTO
        let keyFingerprints: [String: String]?
    }

    private struct PreparedPayload {
        let payload: WSMessagePayloadDTO
        let keyFingerprints: [String: String]
    }

    private struct EncryptionRecipients {
        let keys: [DeviceEncryptionKey]
        let userIDs: Set<String>
    }

    private struct SessionIdentity: Equatable {
        let server: String
        let userID: String
        let deviceID: String
    }

    nonisolated let bus = AsyncEventBus<MessageRepositoryEvent>()

    private let chatAPI: ChatAPI
    private let fileAPI: FileAPI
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
    private var syncRetryTask: Task<Void, Never>?
    private var correlationToClientMessageID: [String: String] = [:]
    private var retriedClientMessageIDs = Set<String>()
    private var rejectionCheckedClientMessageIDs = Set<String>()
    private var pendingTrustChanges: [String: [KeyTrustChange]] = [:]
    private var sending = Set<String>()
    private var isSynchronizing = false
    private var syncGeneration = 0
    private var syncRetryAttempt = 0
    private var realtimeConnected = false
    private var realtimeIdentity: SessionIdentity?

    init(
        chatAPI: ChatAPI,
        fileAPI: FileAPI,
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
        self.fileAPI = fileAPI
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
        realtimeIdentity = nil
        correlationToClientMessageID.removeAll()
        retriedClientMessageIDs.removeAll()
        rejectionCheckedClientMessageIDs.removeAll()
        pendingTrustChanges.removeAll()
        sending.removeAll()
        syncGeneration += 1
        isSynchronizing = false
        syncRetryTask?.cancel()
        syncRetryTask = nil
        syncRetryAttempt = 0
        listenerTask?.cancel()
        listenerTask = nil
    }

    func cachedMessages(chatID: String) async -> [Message] {
        await messageStore.messages(chatID: chatID)
    }

    func history(chatID: String?, recipientID: String?, before: String?, limit: Int,
                 filter: MessageHistoryFilter?) async throws -> MessageHistoryPage {
        do {
            let response = try await chatAPI.history(chatID: chatID, recipientID: recipientID,
                                                     before: before, limit: limit, filter: filter)
            for dto in response.items {
                try await processMessageDTO(dto, acknowledge: false)
            }
            let resolvedChatID = response.items.first?.chatID ?? chatID
            let cached: [Message]
            if let resolvedChatID {
                cached = await messageStore.messages(chatID: resolvedChatID)
            } else {
                cached = []
            }
            let ids = Set(response.items.map(\.id))
            return MessageHistoryPage(messages: cached.filter { ids.contains($0.id) },
                                      nextCursor: response.next_cursor?.isEmpty == false ? response.next_cursor : nil,
                                      conversationExists: true)
        } catch let error as APIError {
            guard recipientID != nil, error.statusCode == 404 else { throw error }
        }

        return MessageHistoryPage(messages: [], nextCursor: nil, conversationExists: false)
    }

    @discardableResult
    func sendText(_ text: String, chatID: String?, recipientID: String?, replyTo: MessageReplyReference?) async throws -> Message {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AppError.operationFailed("Введите сообщение") }
        guard text.unicodeScalars.count <= 4000 else { throw AppError.operationFailed("Сообщение слишком длинное.") }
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
        if let replyTo {
            try await validateReplyTarget(replyTo, chatID: storageChatID)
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
            errorMessage: nil,
            senderDeviceID: await sessionStore.deviceID() ?? profileStore.loadDeviceID(),
            replyTo: replyTo
        )
        try await messageStore.upsertDurably(local)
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

    func sendFile(_ bytes: Data, name: String, mime: String, chatID: String, replyTo: MessageReplyReference?) async throws -> Message {
        guard !bytes.isEmpty, bytes.count + 16 <= 25 * 1024 * 1024,
              !name.isEmpty, name != ".", name != "..", !name.contains("\\"),
              name == URL(fileURLWithPath: name).lastPathComponent,
              !mime.isEmpty else { throw AppError.unsupportedPayload }
        guard let session = await sessionStore.currentSession() else { throw AppError.missingSession }
        if let replyTo {
            try await validateReplyTarget(replyTo, chatID: chatID)
        }
        let clientID = UUID().uuidString.lowercased()
        let context = try MessageContext(chatID: chatID, clientMessageID: clientID,
                                         senderDeviceID: session.deviceID)
        let encrypted = try FileCrypto.seal(bytes, context: context)
        let uploaded = try await fileAPI.upload(chatID: chatID, declaredType: mime, encrypted: encrypted.blob)
        guard uploaded.size == encrypted.blob.count, UUID(uuidString: uploaded.file_id) != nil,
              await sessionStore.deviceID() == session.deviceID else { throw AppError.invalidResponse }
        let attachment = FileAttachment(fileID: uploaded.file_id, name: name, mime: mime,
                                        size: bytes.count, fileKeyBase64: encrypted.key.base64EncodedString(),
                                        fileIVBase64: encrypted.iv.base64EncodedString())
        var local = Message(id: "local-\(clientID)", chatID: chatID, senderID: session.user.id,
                            clientMessageID: clientID, seq: nil, type: .file, text: nil, createdAt: Date(),
                            available: true, status: .sending, isOutgoing: true, recipientID: nil,
                            errorMessage: nil, attachment: attachment, senderDeviceID: session.deviceID,
                            replyTo: replyTo)
        try await messageStore.upsertDurably(local)
        await updateChatPreview(local)
        bus.yield(.messageUpserted(local))
        do {
            try await sendEncrypted(local)
        } catch {
            if isRetryableSendError(error) { return local }
            local.status = .failed
            local.errorMessage = error.localizedDescription
            await messageStore.upsert(local)
            bus.yield(.messageUpserted(local))
            throw error
        }
        return local
    }

    func downloadFile(_ message: Message) async throws -> URL {
        guard message.available, let attachment = message.attachment,
              !attachment.name.isEmpty, attachment.name != ".", attachment.name != "..",
              !attachment.name.contains("\\"),
              attachment.name == URL(fileURLWithPath: attachment.name).lastPathComponent else {
            throw AppError.unsupportedPayload
        }
        let deviceID: String
        if let known = message.senderDeviceID {
            deviceID = known
        } else {
            deviceID = try await senderDeviceID(for: message)
        }
        let context = try MessageContext(chatID: message.chatID, clientMessageID: message.clientMessageID,
                                         senderDeviceID: deviceID)
        let blob = try await fileAPI.download(fileID: attachment.fileID)
        let bytes = try FileCrypto.open(blob, keyBase64: attachment.fileKeyBase64,
                                        ivBase64: attachment.fileIVBase64, expectedSize: attachment.size,
                                        context: context)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(attachment.name)
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private func senderDeviceID(for message: Message) async throws -> String {
        var cursor: String?
        var visited = Set<String>()
        repeat {
            let page = try await chatAPI.history(chatID: message.chatID, recipientID: nil,
                                                 before: cursor, limit: 200)
            if let stored = page.items.first(where: { $0.id == message.id }) {
                return stored.senderDeviceID
            }
            cursor = page.next_cursor?.isEmpty == false ? page.next_cursor : nil
            if let cursor, !visited.insert(cursor).inserted { throw AppError.invalidResponse }
        } while cursor != nil
        throw AppError.operationFailed("Для проверки вложения нужна история сообщения.")
    }

    func retryFailed(messageID: String, chatID: String) async throws {
        let messages = await messageStore.messages(chatID: chatID)
        guard var message = messages.first(where: { $0.id == messageID }) else { return }
        message.status = .sending
        message.errorMessage = nil
        retriedClientMessageIDs.remove(message.clientMessageID)
        rejectionCheckedClientMessageIDs.remove(message.clientMessageID)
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

    func keyTrustChanges(chatID: String) async -> [KeyTrustChange] {
        pendingTrustChanges[chatID] ?? []
    }

    func approveKeyTrustChange(_ change: KeyTrustChange) async throws {
        guard UUID(uuidString: change.userID) != nil, UUID(uuidString: change.deviceID) != nil,
              change.newFingerprint.count == 64,
              change.newFingerprint == change.newFingerprint.lowercased(),
              change.newFingerprint.allSatisfy({ $0.isHexDigit }) else { throw AppError.invalidResponse }
        guard profileStore.trustedFingerprint(userID: change.userID, deviceID: change.deviceID) == change.currentFingerprint else {
            throw AppError.operationFailed("Отпечаток снова изменился. Сверьте актуальное значение перед подтверждением.")
        }
        let response = try await userAPI.keys(userID: change.userID)
        guard response.user_id == change.userID,
              let dto = response.devices.first(where: { $0.device_id == change.deviceID }),
              dto.fingerprint == change.newFingerprint else { throw AppError.invalidResponse }
        try UserMapper.encryptionKey(dto).validate()
        try profileStore.replaceTrustedFingerprint(change.newFingerprint,
                                                    userID: change.userID, deviceID: change.deviceID)
        for chatID in Array(pendingTrustChanges.keys) {
            guard var changes = pendingTrustChanges[chatID] else { continue }
            changes.removeAll { $0.userID == change.userID && $0.deviceID == change.deviceID }
            if changes.isEmpty {
                pendingTrustChanges.removeValue(forKey: chatID)
            } else {
                pendingTrustChanges[chatID] = changes
            }
        }
    }

    func markAsRead(chatID: String, upToMessageID: String) async {
        let payload = WSReadPayloadDTO(chat_id: chatID, up_to_message_id: upToMessageID)
        _ = try? await realtimeService.send(type: "read", payload: payload)
    }

    private func handleRealtimeEvent(_ event: RealtimeServiceEvent) async {
        switch event {
        case .connected(let auth):
            realtimeConnected = true
            syncRetryAttempt = 0
            realtimeIdentity = SessionIdentity(server: profileStore.server,
                                               userID: auth.user_id.lowercased(),
                                               deviceID: auth.device_id.lowercased())
            if let onlineList = auth.online_list {
                bus.yield(.presenceSnapshot(onlineList.filter { UUID(uuidString: $0) != nil }.map { $0.lowercased() }))
            }
            bus.yield(.connectionChanged(true))
            if await synchronize() {
                await flushOutbox()
            }
        case .disconnected:
            realtimeConnected = false
            realtimeIdentity = nil
            bus.yield(.connectionChanged(false))
        case .envelope(let envelope):
            await handleEnvelope(envelope, expectedIdentity: realtimeIdentity)
        }
    }

    private func handleEnvelope(_ envelope: WebSocketEnvelope, expectedIdentity: SessionIdentity?) async {
        switch envelope.type {
        case "message", "message_sync":
            do {
                try await processMessageDTO(envelope.payload.decode(MessageDTO.self), expectedIdentity: expectedIdentity)
            } catch {
                AppLogger.networkError("Realtime message could not be saved")
            }
        case "message_saved":
            do {
                let payload = try envelope.payload.decode(WSMessageSavedPayloadDTO.self)
                guard correlationToClientMessageID[envelope.id] == payload.client_msg_id.lowercased() else {
                    throw AppError.invalidResponse
                }
                try await processMessageSaved(payload)
            } catch {
                AppLogger.networkError("Realtime message confirmation could not be saved")
            }
            correlationToClientMessageID.removeValue(forKey: envelope.id)
        case "status_update":
            do {
                try await processStatusUpdate(envelope.payload.decode(WSStatusUpdatePayloadDTO.self),
                                              expectedIdentity: expectedIdentity)
            } catch {
                AppLogger.networkError("Realtime status could not be saved")
            }
        case "error":
            await processErrorEnvelope(envelope)
        case "unread_update":
            do {
                try await processUnreadUpdate(envelope.payload.decode(WSUnreadUpdatePayloadDTO.self),
                                              expectedIdentity: expectedIdentity)
            } catch {
                AppLogger.networkError("Realtime unread count could not be saved")
            }
        case "presence":
            if let presence = try? envelope.payload.decode(WSPresencePayloadDTO.self),
               UUID(uuidString: presence.user_id) != nil {
                bus.yield(.presenceChanged(userID: presence.user_id.lowercased(), online: presence.online))
            }
        case "group_updated":
            do {
                try await processGroupUpdated(envelope.payload.decode(WSGroupUpdatedPayloadDTO.self),
                                              expectedIdentity: expectedIdentity)
            } catch {
                AppLogger.networkError("Realtime group update could not be applied")
            }
        case "device_event":
            bus.yield(.chatInvalidated)
        default:
            break
        }
    }

    private func validateExpectedIdentity(_ expectedIdentity: SessionIdentity) async throws {
        guard let currentSession = await sessionStore.currentSession(),
              currentSession.user.id.lowercased() == expectedIdentity.userID,
              currentSession.deviceID.lowercased() == expectedIdentity.deviceID,
              profileStore.server == expectedIdentity.server else {
            throw AppError.missingSession
        }
    }

    private func isSuccessfullyDecrypted(_ message: Message) -> Bool {
        guard message.available, message.errorMessage == nil else { return false }
        switch message.type {
        case .text:
            return message.text != nil
        case .file:
            return message.attachment != nil
        case .unknown:
            return false
        }
    }

    private func processMessageDTO(_ dto: MessageDTO, acknowledge: Bool = true,
                                   expectedIdentity: SessionIdentity? = nil) async throws {
        guard UUID(uuidString: dto.id) != nil, UUID(uuidString: dto.senderID) != nil,
              UUID(uuidString: dto.senderDeviceID) != nil, UUID(uuidString: dto.clientMessageID) != nil,
              let sequence = dto.seq, sequence > 0, dto.createdAt >= 0,
              DirectChatID.isDirectID(dto.chatID) || UUID(uuidString: dto.chatID) != nil,
              dto.mentions.allSatisfy({ UUID(uuidString: $0) != nil }),
              dto.status.map({ ["sent", "delivered", "read"].contains($0) }) ?? true,
              ["text", "file"].contains(dto.type) else { throw AppError.invalidResponse }
        guard let currentUserID = (await sessionStore.user())?.id ?? profileStore.loadUser()?.id,
              let deviceID = await sessionStore.deviceID() ?? profileStore.loadDeviceID() else {
            throw AppError.missingSession
        }
        if let expectedIdentity {
            try await validateExpectedIdentity(expectedIdentity)
        }
        var message = MessageMapper.metadata(dto, currentUserID: currentUserID)
        if dto.available {
            do {
                guard let data = dto.data, let iv = dto.iv, let key = dto.key else {
                    throw MessageCryptoError.invalidCiphertext
                }
                let context = try MessageContext(chatID: dto.chatID, clientMessageID: dto.clientMessageID,
                                                 senderDeviceID: dto.senderDeviceID)
                let decoded = try crypto.decrypt(dataBase64: data, ivBase64: iv, wrappedKeyBase64: key,
                                                 deviceID: deviceID, context: context, type: dto.type)
                if let replyMetadata = decoded.replyTo,
                   let replyKind = MessageType(rawValue: replyMetadata.kind),
                   replyKind == .text || replyKind == .file {
                    var verifiedSenderID = replyMetadata.sender_id
                    var verifiedKind = replyKind
                    let cachedMessages = await messageStore.messages(chatID: dto.chatID)
                    if let original = cachedMessages.first(where: { $0.id == replyMetadata.message_id }),
                       isSuccessfullyDecrypted(original) {
                        verifiedSenderID = original.senderID.lowercased()
                        if original.type == .text || original.type == .file {
                            verifiedKind = original.type
                        }
                    }
                    message.replyTo = MessageReplyReference(
                        messageID: replyMetadata.message_id,
                        senderID: verifiedSenderID,
                        kind: verifiedKind,
                        preview: replyMetadata.preview
                    )
                }
                switch decoded.content {
                case .text(let text):
                    message.text = text
                case .file(let file):
                    message.attachment = FileAttachment(fileID: file.fileID, name: file.name,
                                                        mime: file.mime, size: file.size,
                                                        fileKeyBase64: file.keyBase64, fileIVBase64: file.ivBase64)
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

        if let expectedIdentity {
            try await validateExpectedIdentity(expectedIdentity)
        }
        try await messageStore.upsertDurably(message)
        if message.isOutgoing, dto.senderDeviceID == deviceID {
            try? await messageStore.removeEnvelope(clientMessageID: dto.clientMessageID)
        }
        await updateChatPreview(message)
        bus.yield(.messageUpserted(message))

        if acknowledge, !message.isOutgoing {
            let ack = WSAckPayloadDTO(message_id: message.id)
            try await realtimeService.send(type: "ack", payload: ack)
        }
    }

    private func processMessageSaved(_ payload: WSMessageSavedPayloadDTO) async throws {
        let clientMessageID = payload.client_msg_id.lowercased()
        guard UUID(uuidString: clientMessageID) != nil, UUID(uuidString: payload.message_id) != nil,
              let sequence = payload.seq, sequence > 0,
              let createdAtMilliseconds = payload.created_at, createdAtMilliseconds >= 0,
              payload.status == "sent", payload.duplicate != nil,
              DirectChatID.isDirectID(payload.chat_id) || UUID(uuidString: payload.chat_id) != nil else {
            throw AppError.invalidResponse
        }
        retriedClientMessageIDs.remove(clientMessageID)
        rejectionCheckedClientMessageIDs.remove(clientMessageID)
        guard let currentUserID = (await sessionStore.user())?.id ?? profileStore.loadUser()?.id else {
            throw AppError.missingSession
        }
        guard var message = await messageStore.message(clientMessageID: clientMessageID, senderID: currentUserID) else {
            bus.yield(.chatInvalidated)
            return
        }
        if message.chatID != payload.chat_id {
            await messageStore.remove(messageID: message.id, chatID: message.chatID)
            message.chatID = payload.chat_id
        }
        message.clientMessageID = clientMessageID
        message.id = payload.message_id
        message.seq = sequence
        if let createdAt = Date.fromUnixMilliseconds(createdAtMilliseconds) {
            message.createdAt = createdAt
        }
        message.status = MessageMapper.status(payload.status, isOutgoing: message.isOutgoing)
        message.errorMessage = nil
        try await messageStore.upsertDurably(message)
        try? await messageStore.removeEnvelope(clientMessageID: clientMessageID)
        bus.yield(.messageUpserted(message))
        bus.yield(.chatInvalidated)
    }

    private func processStatusUpdate(_ payload: WSStatusUpdatePayloadDTO,
                                     expectedIdentity: SessionIdentity? = nil) async throws {
        guard UUID(uuidString: payload.message_id) != nil, UUID(uuidString: payload.by) != nil,
              payload.at >= 0,
              DirectChatID.isDirectID(payload.chat_id) || UUID(uuidString: payload.chat_id) != nil,
              let status = MessageStatus(rawValue: payload.status),
              ["sent", "delivered", "read"].contains(payload.status) else { throw AppError.invalidResponse }
        if let expectedIdentity {
            try await validateExpectedIdentity(expectedIdentity)
        }
        guard let result = try await messageStore.applyStatusDurably(chatID: payload.chat_id,
                                                                     boundaryMessageID: payload.message_id,
                                                                     status: status,
                                                                     byUserID: payload.by) else { return }
        if let expectedIdentity {
            try await validateExpectedIdentity(expectedIdentity)
        }
        bus.yield(.messageUpserted(result.boundary))
        if result.changed {
            bus.yield(.chatInvalidated)
        }
    }

    private func processUnreadUpdate(_ payload: WSUnreadUpdatePayloadDTO,
                                     expectedIdentity: SessionIdentity? = nil) async throws {
        guard payload.count >= 0,
              DirectChatID.isDirectID(payload.chat_id) || UUID(uuidString: payload.chat_id) != nil else {
            throw AppError.invalidResponse
        }
        if let expectedIdentity {
            try await validateExpectedIdentity(expectedIdentity)
        }
        var chats = await chatStore.load()
        if let index = chats.firstIndex(where: { $0.id == payload.chat_id }) {
            if let expectedIdentity {
                try await validateExpectedIdentity(expectedIdentity)
            }
            chats[index].unreadCount = payload.count
            try await chatStore.saveDurably(chats)
        }
        bus.yield(.chatInvalidated)
    }

    private func processErrorEnvelope(_ envelope: WebSocketEnvelope) async {
        let code = envelope.payload["code"]?.stringValue
            ?? envelope.payload["error"]?["code"]?.stringValue
            ?? ""
        guard let clientMessageID = correlationToClientMessageID.removeValue(forKey: envelope.id) else {
            if code == "ACK_REJECTED" || code == "READ_REJECTED" {
                AppLogger.realtimeDebug("Realtime receipt operation was rejected")
            }
            return
        }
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
            if let pending = await pendingMessage(clientMessageID: clientMessageID),
               let session = await sessionStore.currentSession() {
                do {
                    let context = try MessageContext(chatID: pending.chatID, clientMessageID: pending.clientMessageID,
                                                     senderDeviceID: session.deviceID)
                    _ = try await encryptionRecipients(context: context, recipientID: pending.recipientID,
                                                       currentUserID: session.user.id)
                    if try await findExistingServerMessage(chatID: pending.chatID, recipientID: pending.recipientID,
                                                           context: context, userID: session.user.id,
                                                           expectedPayload: await savedPayload(clientMessageID: clientMessageID)) { return }
                    try? await messageStore.removeEnvelope(clientMessageID: clientMessageID)
                    try await sendEncrypted(pending)
                    return
                } catch {
                    if isRetryableSendError(error) { return }
                    messageText = error.localizedDescription
                }
            }
        }

        if code == "MESSAGE_REJECTED", !rejectionCheckedClientMessageIDs.contains(clientMessageID),
           let pending = await pendingMessage(clientMessageID: clientMessageID),
           let session = await sessionStore.currentSession() {
            rejectionCheckedClientMessageIDs.insert(clientMessageID)
            do {
                let context = try MessageContext(chatID: pending.chatID, clientMessageID: pending.clientMessageID,
                                                 senderDeviceID: session.deviceID)
                if try await findExistingServerMessage(chatID: pending.chatID, recipientID: pending.recipientID,
                                                       context: context, userID: session.user.id,
                                                       expectedPayload: await savedPayload(clientMessageID: clientMessageID)) { return }
            } catch {
                if isRetryableSendError(error) { return }
                messageText = error.localizedDescription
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
        let lifecycleVersion = await sessionStore.sessionLifecycleVersion()
        let context = try MessageContext(chatID: message.chatID, clientMessageID: message.clientMessageID,
                                         senderDeviceID: session.deviceID)
        let saved = try await messageStore.savedEnvelope(clientMessageID: message.clientMessageID)
        let payload: WSMessagePayloadDTO
        if let saved {
            // A lost confirmation is not permission to generate a different ciphertext.
            let pending = try JSONDecoder.amini.decode(PendingEnvelope.self, from: saved)
            guard pending.server == profileStore.server, pending.senderDeviceID == session.deviceID,
                  pending.payload.client_msg_id == context.clientMessageID else { throw AppError.invalidResponse }
            let recipients = try await encryptionRecipients(context: context, recipientID: pending.payload.to,
                                                            currentUserID: session.user.id)
            if try await findExistingServerMessage(chatID: pending.payload.chat_id, recipientID: pending.payload.to,
                                                   context: context, userID: session.user.id,
                                                   expectedPayload: pending.payload) { return }
            let currentFingerprints = Dictionary(uniqueKeysWithValues: recipients.keys.map {
                ($0.deviceID.lowercased(), $0.fingerprint)
            })
            if Set(currentFingerprints.keys) == Set(pending.payload.keys.map { $0.device_id.lowercased() }),
               let storedFingerprints = pending.keyFingerprints,
               storedFingerprints == currentFingerprints {
                payload = pending.payload
            } else {
                let prepared = try await makePayload(message, context: context)
                payload = prepared.payload
                let replacement = PendingEnvelope(server: profileStore.server, senderDeviceID: session.deviceID,
                                                  payload: payload, keyFingerprints: prepared.keyFingerprints)
                try await messageStore.saveEnvelope(try JSONEncoder.amini.encode(replacement),
                                                    clientMessageID: message.clientMessageID)
            }
        } else {
            let prepared = try await makePayload(message, context: context)
            payload = prepared.payload
            let pending = PendingEnvelope(server: profileStore.server, senderDeviceID: session.deviceID,
                                          payload: payload, keyFingerprints: prepared.keyFingerprints)
            let data = try JSONEncoder.amini.encode(pending)
            try await messageStore.saveEnvelope(data, clientMessageID: message.clientMessageID)
        }
        guard await sessionStore.deviceID() == session.deviceID,
              await sessionStore.user()?.id == session.user.id,
              await sessionStore.sessionLifecycleVersion() == lifecycleVersion else { throw AppError.missingSession }
        try await transmit(payload)
    }

    private func savedPayload(clientMessageID: String) async -> WSMessagePayloadDTO? {
        guard let data = try? await messageStore.savedEnvelope(clientMessageID: clientMessageID),
              let pending = try? JSONDecoder.amini.decode(PendingEnvelope.self, from: data) else { return nil }
        return pending.payload
    }

    private func findExistingServerMessage(chatID: String?, recipientID: String?,
                                           context: MessageContext, userID: String,
                                           expectedPayload: WSMessagePayloadDTO? = nil) async throws -> Bool {
        do {
            var cursor: String?
            var visited = Set<String>()
            repeat {
                let page = try await chatAPI.history(chatID: chatID, recipientID: recipientID, before: cursor, limit: 200)
                if let stored = page.items.first(where: {
                    $0.senderDeviceID == context.senderDeviceID && $0.clientMessageID == context.clientMessageID
                }) {
                    guard stored.chatID == context.chatID, stored.senderID == userID else { throw AppError.invalidResponse }
                    guard let expectedPayload else { throw AppError.invalidResponse }
                    let currentKey = expectedPayload.keys.first { $0.device_id.lowercased() == context.senderDeviceID }?.key
                    guard stored.type == expectedPayload.type, stored.data == expectedPayload.data,
                          stored.iv == expectedPayload.iv, stored.key == currentKey,
                          stored.mentions.map({ $0.lowercased() }) == expectedPayload.mentions.map({ $0.lowercased() }) else {
                        throw AppError.operationFailed("По этому client_msg_id на сервере уже есть другое сообщение.")
                    }
                    try await processMessageDTO(stored, acknowledge: false)
                    return true
                }
                cursor = page.next_cursor?.isEmpty == false ? page.next_cursor : nil
                if let cursor, !visited.insert(cursor).inserted { throw AppError.invalidResponse }
            } while cursor != nil
        } catch let error as APIError where error.statusCode == 404 && recipientID != nil {
            // A new direct chat may not have reached the server yet.
        }
        return false
    }

    private func clientReplyMetadata(for reply: MessageReplyReference) throws -> ClientMessageReplyMetadata {
        guard let metadata = ClientMessageReplyMetadata.make(
            messageID: reply.messageID,
            senderID: reply.senderID,
            kind: reply.kind.rawValue,
            preview: reply.preview
        ) else { throw AppError.unsupportedPayload }
        return metadata
    }

    private func validateReplyTarget(_ reply: MessageReplyReference, chatID: String) async throws {
        _ = try clientReplyMetadata(for: reply)
        let messages = await messageStore.messages(chatID: chatID)
        guard let original = messages.first(where: { $0.id == reply.messageID }),
              original.available,
              original.type == reply.kind,
              original.senderID.lowercased() == reply.senderID.lowercased() else {
            throw AppError.unsupportedPayload
        }
    }

    private func makePayload(_ message: Message, context: MessageContext) async throws -> PreparedPayload {
        let recipients = try await encryptionRecipients(context: context, recipientID: message.recipientID,
                                                        currentUserID: message.senderID)
        var mentionedUserIDs: [String] = []
        if message.type == .text, let text = message.text {
            mentionedUserIDs = await resolveMentionedUserIDs(in: text, participantIDs: recipients.userIDs)
        }
        let replyMetadata = try message.replyTo.map { try clientReplyMetadata(for: $0) }
        let encrypted: EncryptedPayload
        switch message.type {
        case .text:
            guard let text = message.text else { throw AppError.unsupportedPayload }
            encrypted = try crypto.encryptText(text, replyTo: replyMetadata, context: context, deviceKeys: recipients.keys)
        case .file:
            guard let file = message.attachment else { throw AppError.unsupportedPayload }
            encrypted = try crypto.encryptFileDescription(
                ClientFileDescription(fileID: file.fileID, name: file.name, mime: file.mime, size: file.size,
                                      keyBase64: file.fileKeyBase64, ivBase64: file.fileIVBase64),
                replyTo: replyMetadata,
                context: context,
                deviceKeys: recipients.keys
            )
        default:
            throw AppError.unsupportedPayload
        }
        let payload = WSMessagePayloadDTO(
            client_msg_id: context.clientMessageID,
            to: message.recipientID,
            chat_id: message.recipientID == nil ? context.chatID : nil,
            type: message.type.rawValue,
            data: encrypted.dataBase64,
            iv: encrypted.ivBase64,
            keys: encrypted.wrappedKeys.map { WSMessageKeyDTO(device_id: $0.deviceID, key: $0.wrappedKeyBase64) },
            mentions: mentionedUserIDs
        )
        let keyFingerprints = Dictionary(uniqueKeysWithValues: recipients.keys.map {
            ($0.deviceID.lowercased(), $0.fingerprint)
        })
        return PreparedPayload(payload: payload, keyFingerprints: keyFingerprints)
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

    private func encryptionRecipients(context: MessageContext, recipientID: String?, currentUserID: String) async throws -> EncryptionRecipients {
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
        var trustChanges: [KeyTrustChange] = []
        var seen = Set<String>()
        for userID in Set(userIDs).sorted() {
            var response = try await userAPI.keys(userID: userID)
            guard response.user_id == userID else { throw AppError.invalidResponse }
            if userID == currentUserID, !response.devices.contains(where: { $0.device_id == context.senderDeviceID }) {
                try await deviceKeyRegistrar()
                response = try await userAPI.keys(userID: userID)
                guard response.user_id == userID else { throw AppError.invalidResponse }
            }
            if response.devices.isEmpty {
                if DirectChatID.isDirectID(chatID), userID != currentUserID {
                    throw AppError.operationFailed("У участника чата нет устройств с ключом шифрования.")
                }
                continue
            }
            for key in response.devices.map(UserMapper.encryptionKey) {
                guard seen.insert(key.deviceID).inserted else { throw MessageCryptoError.invalidKey }
                try key.validate()
                if key.deviceID == context.senderDeviceID {
                    guard userID == currentUserID else { throw MessageCryptoError.invalidKey }
                    try crypto.verifyLocalKey(key)
                }
                if let pinned = profileStore.trustedFingerprint(userID: userID, deviceID: key.deviceID),
                   pinned != key.fingerprint {
                    trustChanges.append(KeyTrustChange(chatID: chatID, userID: userID, deviceID: key.deviceID,
                                                       currentFingerprint: pinned, newFingerprint: key.fingerprint))
                } else {
                    try profileStore.trust(fingerprint: key.fingerprint, userID: userID, deviceID: key.deviceID)
                }
                keys.append(key)
            }
        }
        if !trustChanges.isEmpty {
            var pending = pendingTrustChanges[chatID] ?? []
            for change in trustChanges where !pending.contains(where: {
                $0.userID == change.userID && $0.deviceID == change.deviceID &&
                $0.currentFingerprint == change.currentFingerprint && $0.newFingerprint == change.newFingerprint
            }) {
                pending.append(change)
            }
            pendingTrustChanges[chatID] = pending
            bus.yield(.keyTrustRequired(pending))
            throw AppError.keyTrustRequired
        }
        pendingTrustChanges.removeValue(forKey: chatID)
        guard seen.contains(context.senderDeviceID) else { throw AppError.deviceKeyUnavailable }
        return EncryptionRecipients(keys: keys, userIDs: Set(userIDs.map { $0.lowercased() }))
    }

    private func resolveMentionedUserIDs(in text: String, participantIDs: Set<String>) async -> [String] {
        guard text.contains("@") else { return [] }
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\S)@([A-Za-z0-9_.-]+)"#) else { return [] }
        let source = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: source.length))
        var result: [String] = []
        var seen = Set<String>()
        for match in matches {
            var candidate = source.substring(with: match.range(at: 1))
            guard candidate.count <= 50 else { continue }
            while !candidate.isEmpty {
                let response = try? await userAPI.searchUsers(query: candidate, limit: 50, cursor: nil)
                if let user = response?.items.first(where: {
                    $0.username.lowercased() == candidate.lowercased() && participantIDs.contains($0.id.lowercased())
                }) {
                    let id = user.id.lowercased()
                    if seen.insert(id).inserted { result.append(id) }
                    break
                }
                guard candidate.last == "." else { break }
                candidate.removeLast()
            }
        }
        return result
    }

    private func isRetryableSendError(_ error: Error) -> Bool {
        if error is URLError { return true }
        if let apiError = error as? APIError {
            return apiError.statusCode == 429 || (apiError.statusCode ?? 0) >= 500
        }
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

    @discardableResult
    private func synchronize(cancelsPendingRetry: Bool = true) async -> Bool {
        guard !isSynchronizing else { return false }
        if cancelsPendingRetry {
            syncRetryTask?.cancel()
            syncRetryTask = nil
        }
        isSynchronizing = true
        let generation = syncGeneration
        defer {
            if generation == syncGeneration { isSynchronizing = false }
        }
        guard let deviceID = await sessionStore.deviceID(), let userID = await sessionStore.user()?.id else { return false }
        let server = profileStore.server
        let identity = SessionIdentity(server: server, userID: userID.lowercased(), deviceID: deviceID.lowercased())

        do {
            var since = syncStateStore.lastSeq(server: server, userID: userID, deviceID: deviceID)
            var hasMore = true
            while hasMore {
                guard generation == syncGeneration else { return false }
                let pageStartSeq = since
                let response = try await chatAPI.sync(sinceSeq: since, limit: 200)
                for event in response.events {
                    guard generation == syncGeneration else { return false }
                    guard event.seq > since else { throw AppError.invalidResponse }
                    try await validateExpectedIdentity(identity)
                    try await processSyncEvent(event, expectedIdentity: identity)
                    try await validateExpectedIdentity(identity)
                    guard generation == syncGeneration else { return false }
                    try syncStateStore.setLastSeq(event.seq, server: server, userID: userID, deviceID: deviceID)
                    since = event.seq
                }
                guard response.last_seq == since else { throw AppError.invalidResponse }
                hasMore = response.has_more
                if hasMore && since == pageStartSeq {
                    AppLogger.networkError("Sync stopped because the server returned a non-progressing page")
                    throw AppError.invalidResponse
                }
            }
            guard generation == syncGeneration else { return false }
            syncRetryAttempt = 0
            bus.yield(.syncFinished)
            return true
        } catch {
            AppLogger.networkError("Sync failed: \(error.localizedDescription)")
            guard generation == syncGeneration, realtimeConnected,
                  shouldRetrySync(after: error), syncRetryAttempt < 3 else { return false }
            syncRetryAttempt += 1
            syncRetryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard await self.isCurrentSyncGeneration(generation) else { return }
                if await self.synchronize(cancelsPendingRetry: false) {
                    await self.flushOutbox()
                }
            }
        }
        return false
    }

    private func isCurrentSyncGeneration(_ generation: Int) -> Bool {
        generation == syncGeneration
    }

    private func shouldRetrySync(after error: Error) -> Bool {
        if error is URLError { return true }
        if let apiError = error as? APIError {
            return apiError.statusCode == 429 || (apiError.statusCode ?? 0) >= 500
        }
        guard let appError = error as? AppError else { return false }
        return appError == .networkUnavailable || appError == .offline || appError == .missingAccessToken
    }

    private func processSyncEvent(_ event: SyncEventDTO, expectedIdentity: SessionIdentity) async throws {
        switch event.type {
        case "message", "message_sync":
            try await processMessageDTO(event.payload.decode(MessageDTO.self), expectedIdentity: expectedIdentity)
        case "status_update":
            try await processStatusUpdate(event.payload.decode(WSStatusUpdatePayloadDTO.self),
                                          expectedIdentity: expectedIdentity)
        case "unread_update":
            try await processUnreadUpdate(event.payload.decode(WSUnreadUpdatePayloadDTO.self),
                                          expectedIdentity: expectedIdentity)
        case "group_updated":
            try await processGroupUpdated(event.payload.decode(WSGroupUpdatedPayloadDTO.self),
                                          expectedIdentity: expectedIdentity)
        case "device_event":
            try validateDeviceEvent(event.payload.decode(WSDeviceEventPayloadDTO.self))
            bus.yield(.chatInvalidated)
        case "notification":
            let payload = try event.payload.decode(WSNotificationPayloadDTO.self)
            guard UUID(uuidString: payload.message_id) != nil, UUID(uuidString: payload.sender_id) != nil,
                  payload.priority == "normal",
                  DirectChatID.isDirectID(payload.chat_id) || UUID(uuidString: payload.chat_id) != nil else {
                throw AppError.invalidResponse
            }
            bus.yield(.chatInvalidated)
        default:
            AppLogger.networkError("Unsupported sync event type")
            throw AppError.invalidResponse
        }
    }

    private func processGroupUpdated(_ payload: WSGroupUpdatedPayloadDTO,
                                     expectedIdentity: SessionIdentity? = nil) async throws {
        try validateGroupUpdated(payload)
        let currentUserID = (await sessionStore.user())?.id
        if payload.action == "created" ||
            ((payload.action == "add" || payload.action == "remove") && payload.user_id == currentUserID) {
            if let expectedIdentity {
                try await validateExpectedIdentity(expectedIdentity)
            }
            try await messageStore.replaceAllDurably([], chatID: payload.chat_id)
        }
        bus.yield(.chatInvalidated)
    }

    private func validateGroupUpdated(_ payload: WSGroupUpdatedPayloadDTO) throws {
        guard DirectChatID.isDirectID(payload.chat_id) || UUID(uuidString: payload.chat_id) != nil,
              ["created", "add", "remove", "role"].contains(payload.action) else { throw AppError.invalidResponse }
        if payload.action == "created" {
            guard let name = payload.name, (1...100).contains(name.unicodeScalars.count) else { throw AppError.invalidResponse }
        } else {
            guard let userID = payload.user_id, UUID(uuidString: userID) != nil else { throw AppError.invalidResponse }
        }
        if payload.action == "role" {
            guard let role = payload.role, ["admin", "member"].contains(role) else { throw AppError.invalidResponse }
        } else if let role = payload.role, !role.isEmpty {
            guard ["owner", "admin", "member"].contains(role) else { throw AppError.invalidResponse }
        }
    }

    private func validateDeviceEvent(_ payload: WSDeviceEventPayloadDTO) throws {
        guard UUID(uuidString: payload.device_id) != nil,
              ["key_registered", "key_changed", "device_revoked"].contains(payload.event) else {
            throw AppError.invalidResponse
        }
        if payload.event == "device_revoked" {
            guard payload.fingerprint == nil else { throw AppError.invalidResponse }
        } else {
            guard let fingerprint = payload.fingerprint,
                  fingerprint.count == 64, fingerprint.allSatisfy({ $0.isHexDigit }),
                  fingerprint == fingerprint.lowercased() else { throw AppError.invalidResponse }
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
