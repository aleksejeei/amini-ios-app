import Foundation
import Combine
import CommonCrypto
import Security
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

enum AppLockBiometry: Equatable, Sendable {
    case none
    case faceID
    case touchID
    case other

    var title: String {
        switch self {
        case .none: return "Биометрия недоступна"
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .other: return "Биометрия"
        }
    }

    var systemImage: String {
        switch self {
        case .none: return "lock"
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .other: return "person.crop.circle.badge.checkmark"
        }
    }
}

struct AppLockState: Equatable {
    var isEnabled = false
    var isLocked = false
    var biometry: AppLockBiometry = .none
    var failedAttempts = 0
    var lockoutUntil: Date?
    var isAuthenticating = false
    var isStorageUnavailable = false
}

enum AppLockFormat {
    static let length = 6

    static func sanitized(_ value: String) -> String {
        String(value.filter { "0123456789".contains($0) }.prefix(length))
    }

    static func isValid(_ value: String) -> Bool {
        value.count == length && value.allSatisfy { "0123456789".contains($0) }
    }
}

enum AppLockError: LocalizedError, Equatable, Sendable {
    case invalidPasscodeFormat
    case passcodeNotEnabled
    case passcodeAlreadyEnabled
    case incorrectPasscode
    case lockedOut
    case biometryUnavailable
    case biometryCancelled
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPasscodeFormat:
            return "Код-пароль должен состоять ровно из 6 цифр."
        case .passcodeNotEnabled:
            return "Код-пароль не включён."
        case .passcodeAlreadyEnabled:
            return "Код-пароль уже включён."
        case .incorrectPasscode:
            return "Неверный код-пароль."
        case .lockedOut:
            return "Слишком много неверных попыток. Попробуйте позже."
        case .biometryUnavailable:
            return "Face ID или Touch ID сейчас недоступен. Введите код-пароль."
        case .biometryCancelled:
            return "Биометрическая проверка отменена."
        case .operationFailed(let message):
            return message
        }
    }
}

@MainActor
final class AppLockStore: ObservableObject {
    private struct StoredLock: Codable {
        var salt: Data
        var digest: Data
        var iterations: Int
    }

    private static let verifierKey = "applock.verifier.v1"
    private static let failedAttemptsKey = "applock.failedAttempts.v1"
    private static let lockoutUntilKey = "applock.lockoutUntil.v1"
    private static let digestIterations = 30_000

    @Published private(set) var state = AppLockState()

    private let keychain: KeychainStore

    init(keychain: KeychainStore) {
        self.keychain = keychain
        var initial = AppLockState()
        do {
            if let data = try keychain.readData(forKey: Self.verifierKey) {
                _ = try JSONDecoder().decode(StoredLock.self, from: data)
                initial.isEnabled = true
                initial.isLocked = true
            }
            if let rawAttempts = try keychain.readData(forKey: Self.failedAttemptsKey),
               let text = String(data: rawAttempts, encoding: .utf8),
               let attempts = Int(text) {
                initial.failedAttempts = attempts
            }
            if let rawLockout = try keychain.readData(forKey: Self.lockoutUntilKey),
               let text = String(data: rawLockout, encoding: .utf8),
               let timestamp = TimeInterval(text) {
                initial.lockoutUntil = Date(timeIntervalSince1970: timestamp)
            }
        } catch {
            initial.isEnabled = true
            initial.isLocked = true
            initial.isStorageUnavailable = true
        }
        state = initial
        refreshBiometry()
    }

    func enable(passcode: String) throws {
        guard AppLockFormat.isValid(passcode) else { throw AppLockError.invalidPasscodeFormat }
        guard !state.isEnabled else { throw AppLockError.passcodeAlreadyEnabled }
        let salt = try randomSalt()
        let digest = try Self.digest(passcode: passcode, salt: salt, iterations: Self.digestIterations)
        let record = StoredLock(salt: salt, digest: digest, iterations: Self.digestIterations)
        let encoded = try JSONEncoder().encode(record)
        try keychain.setDataDurably(encoded, forKey: Self.verifierKey)
        clearAttemptStorage()
        state.isEnabled = true
        state.isLocked = false
        state.failedAttempts = 0
        state.lockoutUntil = nil
        state.isStorageUnavailable = false
        refreshBiometry()
    }

    func disable(passcode: String) throws {
        guard state.isEnabled else { throw AppLockError.passcodeNotEnabled }
        try validate(passcode: passcode)
        keychain.removeValue(forKey: Self.verifierKey)
        clearAttemptStorage()
        state.isEnabled = false
        state.isLocked = false
        state.failedAttempts = 0
        state.lockoutUntil = nil
    }

    func verifyCurrentPasscode(_ passcode: String) throws {
        guard state.isEnabled else { throw AppLockError.passcodeNotEnabled }
        try validate(passcode: passcode)
    }

    func changePasscode(currentPasscode: String, newPasscode: String) throws {
        guard state.isEnabled else { throw AppLockError.passcodeNotEnabled }
        guard AppLockFormat.isValid(newPasscode) else { throw AppLockError.invalidPasscodeFormat }
        try validate(passcode: currentPasscode)
        let salt = try randomSalt()
        let digest = try Self.digest(passcode: newPasscode, salt: salt, iterations: Self.digestIterations)
        let record = StoredLock(salt: salt, digest: digest, iterations: Self.digestIterations)
        let encoded = try JSONEncoder().encode(record)
        try keychain.setDataDurably(encoded, forKey: Self.verifierKey)
        clearAttemptStorage()
        state.failedAttempts = 0
        state.lockoutUntil = nil
    }

    func unlock(passcode: String) throws {
        guard state.isEnabled else { throw AppLockError.passcodeNotEnabled }
        try validate(passcode: passcode)
        state.isLocked = false
    }

    func unlockWithBiometrics() async throws {
        guard state.isEnabled else { throw AppLockError.passcodeNotEnabled }
        guard state.isLocked else { return }
        guard !state.isAuthenticating else { return }
        refreshBiometry()
        guard state.biometry != .none else { throw AppLockError.biometryUnavailable }
        state.isAuthenticating = true
        defer { state.isAuthenticating = false }
        #if canImport(LocalAuthentication)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let context = LAContext()
            context.localizedCancelTitle = "Отмена"
            context.localizedFallbackTitle = "Ввести код-пароль"
            context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Разблокируйте Amini"
            ) { success, error in
                Task { @MainActor in
                    if success {
                        self.registerSuccessfulUnlock()
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: self.mapBiometryError(error))
                    }
                }
            }
        }
        #else
        throw AppLockError.biometryUnavailable
        #endif
    }

    func refreshBiometry() {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            state.biometry = .none
            return
        }
        switch context.biometryType {
        case .faceID:
            state.biometry = .faceID
        case .touchID:
            state.biometry = .touchID
        default:
            state.biometry = .other
        }
        #else
        state.biometry = .none
        #endif
    }

    private func validate(passcode: String) throws {
        guard AppLockFormat.isValid(passcode) else { throw AppLockError.invalidPasscodeFormat }
        try ensureAttemptIsAllowed()
        guard let record = try storedLock() else { throw AppLockError.passcodeNotEnabled }
        let candidate = try Self.digest(passcode: passcode, salt: record.salt, iterations: record.iterations)
        guard constantTimeEqual(candidate, record.digest) else {
            registerFailedAttempt()
            if isCurrentlyLockedOut() {
                throw AppLockError.lockedOut
            }
            throw AppLockError.incorrectPasscode
        }
        clearAttemptStorage()
        state.failedAttempts = 0
        state.lockoutUntil = nil
    }

    private func storedLock() throws -> StoredLock? {
        guard let data = try keychain.readData(forKey: Self.verifierKey) else { return nil }
        return try JSONDecoder().decode(StoredLock.self, from: data)
    }

    private func registerSuccessfulUnlock() {
        clearAttemptStorage()
        state.failedAttempts = 0
        state.lockoutUntil = nil
        state.isLocked = false
    }

    private func ensureAttemptIsAllowed() throws {
        guard let until = state.lockoutUntil else { return }
        guard until.timeIntervalSinceNow > 0 else {
            state.lockoutUntil = nil
            keychain.removeValue(forKey: Self.lockoutUntilKey)
            return
        }
        throw AppLockError.lockedOut
    }

    private func registerFailedAttempt() {
        state.failedAttempts += 1
        keychain.setString(String(state.failedAttempts), forKey: Self.failedAttemptsKey)
        guard state.failedAttempts >= 5 else { return }
        let exponent = min(state.failedAttempts - 5, 3)
        let duration = TimeInterval(30 << exponent)
        let until = Date().addingTimeInterval(duration)
        state.lockoutUntil = until
        keychain.setString(String(until.timeIntervalSince1970), forKey: Self.lockoutUntilKey)
    }

    private func isCurrentlyLockedOut() -> Bool {
        guard let until = state.lockoutUntil else { return false }
        return until.timeIntervalSinceNow > 0
    }

    private func clearAttemptStorage() {
        keychain.removeValue(forKey: Self.failedAttemptsKey)
        keychain.removeValue(forKey: Self.lockoutUntilKey)
    }

    private func mapBiometryError(_ error: Error?) -> Error {
        #if canImport(LocalAuthentication)
        guard let laError = error as? LAError else {
            return AppLockError.operationFailed(error?.localizedDescription ?? "Не удалось выполнить биометрическую проверку.")
        }
        switch laError.code {
        case .userCancel, .userFallback, .systemCancel, .appCancel:
            return AppLockError.biometryCancelled
        case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout:
            return AppLockError.biometryUnavailable
        default:
            return AppLockError.operationFailed(laError.localizedDescription)
        }
        #else
        return AppLockError.biometryUnavailable
        #endif
    }

    private func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<lhs.count {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }

    private func randomSalt() throws -> Data {
        let count = 32
        var result = Data(count: count)
        let status = result.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw AppLockError.operationFailed("Не удалось создать криптографическую соль.")
        }
        return result
    }

    private static func digest(passcode: String, salt: Data, iterations: Int) throws -> Data {
        guard iterations > 0, iterations <= Int(UInt32.max), !salt.isEmpty else {
            throw AppLockError.operationFailed("Повреждены параметры проверки код-пароля.")
        }
        let passwordBytes = Data(passcode.utf8)
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = passwordBytes.withUnsafeBytes { passwordBuffer in
            salt.withUnsafeBytes { saltBuffer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBuffer.baseAddress?.assumingMemoryBound(to: Int8.self),
                    passwordBytes.count,
                    saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &bytes,
                    bytes.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw AppLockError.operationFailed("Не удалось проверить код-пароль.")
        }
        return Data(bytes)
    }
}
