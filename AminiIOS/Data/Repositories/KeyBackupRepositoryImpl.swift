import Foundation
import Security

actor KeyBackupRepositoryImpl: KeyBackupRepository {
    private struct Archive: Codable {
        struct Key: Codable {
            let fingerprint: String
            let pkcs8: String
        }
        let keys: [Key]
    }

    private let api: RecoveryAPI
    private let userAPI: UserAPI
    private let messages: any MessageRepository
    private let keys: DeviceKeyManager
    private let sessionStore: SessionStore
    private let profileStore: CachedProfileStore

    init(api: RecoveryAPI, userAPI: UserAPI, messages: any MessageRepository,
         keys: DeviceKeyManager, sessionStore: SessionStore, profileStore: CachedProfileStore) {
        self.api = api
        self.userAPI = userAPI
        self.messages = messages
        self.keys = keys
        self.sessionStore = sessionStore
        self.profileStore = profileStore
    }

    func backups() async throws -> [KeyBackupInfo] {
        let response = try await api.backups()
        return response.items.map {
            KeyBackupInfo(deviceID: $0.device_id,
                          createdAt: Date.fromUnixMilliseconds($0.created_at) ?? .distantPast,
                          updatedAt: Date.fromUnixMilliseconds($0.updated_at) ?? .distantPast)
        }
    }

    func createBackup(password: String) async throws {
        guard !password.isEmpty, let session = await sessionStore.currentSession() else {
            throw AppError.missingSession
        }
        let current = try await api.backups()
        var archiveKeys: [Archive.Key] = []
        if let existing = current.items.first(where: { $0.device_id == session.deviceID }) {
            do {
                let existingPlaintext = try KeyBackupCrypto.open(
                    existing.encrypted_blob, password: password,
                    userID: session.user.id, sourceDeviceID: session.deviceID
                )
                let existingArchive = try JSONDecoder.amini.decode(Archive.self, from: existingPlaintext)
                guard !existingArchive.keys.isEmpty,
                      Set(existingArchive.keys.map(\.fingerprint)).count == existingArchive.keys.count else {
                    throw MessageCryptoError.invalidKey
                }
                for item in existingArchive.keys {
                    guard let bytes = Data(base64Encoded: item.pkcs8) else { throw MessageCryptoError.invalidKey }
                    _ = try keys.importTemporaryPKCS8(bytes, expectedFingerprint: item.fingerprint)
                }
                archiveKeys = existingArchive.keys
            } catch {
                throw AppError.operationFailed("Существующую копию нельзя проверить этим паролем. Автоматическая перезапись не выполняется.")
            }
        }
        let publicKey = try keys.publicKeySPKIBase64(deviceID: session.deviceID)
        let fingerprint = try DeviceKeyManager.fingerprint(publicKey)
        let published = try await publishedFingerprint(userID: session.user.id, deviceID: session.deviceID)
        guard fingerprint == published else { throw MessageCryptoError.invalidKey }
        let privatePKCS8 = try keys.exportPrivateKeyPKCS8(deviceID: session.deviceID)
        if !archiveKeys.contains(where: { $0.fingerprint == fingerprint }) {
            archiveKeys.append(.init(fingerprint: fingerprint, pkcs8: privatePKCS8.base64EncodedString()))
        }
        let archive = Archive(keys: archiveKeys)
        let plaintext = try JSONEncoder.amini.encode(archive)
        let blob = try KeyBackupCrypto.seal(plaintext, password: password,
                                             userID: session.user.id, sourceDeviceID: session.deviceID)
        guard await sessionStore.deviceID() == session.deviceID else { throw AppError.missingSession }
        let result = try await api.saveBackup(deviceID: session.deviceID, encryptedBlob: blob)
        guard result.device_id == session.deviceID else { throw AppError.invalidResponse }
    }

    func deleteBackup(deviceID: String) async throws {
        try await api.deleteBackup(deviceID: deviceID)
    }

    func restoreHistory(sourceDeviceID: String, password: String) async throws -> Int {
        guard !password.isEmpty, let session = await sessionStore.currentSession(),
              UUID(uuidString: sourceDeviceID) != nil, sourceDeviceID != session.deviceID else {
            throw AppError.invalidResponse
        }
        let backupList = try await api.backups()
        guard let backup = backupList.items.first(where: { $0.device_id == sourceDeviceID }) else {
            throw AppError.operationFailed("У исходного устройства нет резервной копии.")
        }
        let plaintext = try KeyBackupCrypto.open(backup.encrypted_blob, password: password,
                                                  userID: session.user.id, sourceDeviceID: sourceDeviceID)
        let archive = try JSONDecoder.amini.decode(Archive.self, from: plaintext)
        guard !archive.keys.isEmpty,
              Set(archive.keys.map(\.fingerprint)).count == archive.keys.count else { throw MessageCryptoError.invalidKey }
        let sourceKeys: [SecKey] = try archive.keys.map { item in
            guard let bytes = Data(base64Encoded: item.pkcs8) else { throw MessageCryptoError.invalidKey }
            return try keys.importTemporaryPKCS8(bytes, expectedFingerprint: item.fingerprint)
        }
        let targetSPKI = try keys.publicKeySPKIBase64(deviceID: session.deviceID)
        let targetFingerprint = try DeviceKeyManager.fingerprint(targetSPKI)
        guard try await publishedFingerprint(userID: session.user.id, deviceID: session.deviceID) == targetFingerprint else {
            throw AppError.deviceKeyUnavailable
        }
        let scope = StorageScope(server: profileStore.server, userID: session.user.id, deviceID: session.deviceID)
        let pendingURL = try pendingFile(scope: scope, sourceID: sourceDeviceID)
        var after: Int64 = 0
        var recovered = 0
        var affected: [String: Set<String>] = [:]
        if FileManager.default.fileExists(atPath: pendingURL.path) {
            if let pending = try? JSONDecoder.amini.decode(RestoreKeysRequestDTO.self, from: Data(contentsOf: pendingURL)),
               pending.source_device_id == sourceDeviceID, pending.target_fingerprint == targetFingerprint {
                try await submit(pending, pendingURL: pendingURL)
                recovered += pending.keys.count
            } else {
                try FileManager.default.removeItem(at: pendingURL)
            }
        }

        var hasMore = true
        while hasMore {
            guard await sessionStore.deviceID() == session.deviceID,
                  profileStore.server == scope.server else { throw AppError.missingSession }
            let page = try await api.page(sourceID: sourceDeviceID, afterSeq: after)
            guard page.source_device_id == sourceDeviceID, page.target_device_id == session.deviceID,
                  page.target_fingerprint == targetFingerprint, page.last_seq >= after else {
                throw AppError.invalidResponse
            }
            var batch: [RecoveryKeyDTO] = []
            for item in page.items {
                let context = try MessageContext(chatID: item.chat_id, clientMessageID: item.client_msg_id,
                                                 senderDeviceID: item.sender_device_id)
                guard UUID(uuidString: item.message_id) != nil else { throw AppError.invalidResponse }
                guard let keyData = sourceKeys.lazy.compactMap({
                    try? DeviceKeyManager.unwrapTemporaryKey(item.key, with: $0)
                }).first,
                      let content = try? MessageCrypto.open(dataBase64: item.data, ivBase64: item.iv,
                                                            keyData: keyData, context: context),
                      ClientMessagePayload.decode(content, type: item.type) != .unsupported,
                      let wrappedData = try? keys.encryptKey(keyData, publicKeySPKIBase64: targetSPKI) else {
                    continue
                }
                let wrapped = wrappedData.base64EncodedString()
                guard (try? keys.decryptWrappedKey(wrapped, deviceID: session.deviceID)) == keyData else {
                    continue
                }
                batch.append(RecoveryKeyDTO(message_id: item.message_id, key: wrapped))
                affected[item.chat_id, default: []].insert(item.message_id)
            }
            if !batch.isEmpty {
                let request = RestoreKeysRequestDTO(source_device_id: sourceDeviceID,
                                                     target_fingerprint: targetFingerprint, keys: batch)
                try JSONEncoder.amini.encode(request).write(to: pendingURL, options: [.atomic, .completeFileProtection])
                try await submit(request, pendingURL: pendingURL)
                recovered += batch.count
            }
            hasMore = page.has_more
            guard !hasMore || page.last_seq > after else { throw AppError.invalidResponse }
            after = page.last_seq
        }
        for (chatID, expectedIDs) in affected {
            var found = Set<String>()
            var cursor: String?
            var visited = Set<String>()
            repeat {
                let result = try await messages.history(chatID: chatID, recipientID: nil,
                                                        before: cursor, limit: 200, filter: nil)
                found.formUnion(result.messages.filter { $0.available && ($0.text != nil || $0.attachment != nil) }.map(\.id))
                cursor = result.nextCursor
                if let cursor, !visited.insert(cursor).inserted { throw AppError.invalidResponse }
            } while cursor != nil && !expectedIDs.isSubset(of: found)
            guard expectedIDs.isSubset(of: found) else { throw AppError.invalidResponse }
        }
        return recovered
    }

    private func publishedFingerprint(userID: String, deviceID: String) async throws -> String {
        // Use the same public key lookup as message fan-out, not the backup blob.
        let response = try await userAPI.keys(userID: userID)
        guard response.user_id == userID,
              let key = response.devices.first(where: { $0.device_id == deviceID }) else {
            throw AppError.deviceKeyUnavailable
        }
        return key.fingerprint
    }

    private func pendingFile(scope: StorageScope, sourceID: String) throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Amini/Accounts/\(scope.directoryName)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("recovery-\(sourceID).json")
    }

    private func submit(_ request: RestoreKeysRequestDTO, pendingURL: URL) async throws {
        let result = try await api.restore(request)
        guard result.accepted == request.keys.count else { throw AppError.invalidResponse }
        try FileManager.default.removeItem(at: pendingURL)
    }
}
