import Foundation

enum SessionRefreshApplyResult: Equatable, Sendable {
    case applied
    case alreadyApplied
    case changed
}

actor SessionStore {
    private var session: AuthSession?
    private var lifecycleVersion = 0

    func setSession(_ session: AuthSession) {
        lifecycleVersion += 1
        self.session = session
    }

    func sessionLifecycleVersion() -> Int {
        lifecycleVersion
    }

    func currentSession() -> AuthSession? {
        session
    }

    func accessToken() -> String? {
        session?.accessToken
    }

    func user() -> User? {
        session?.user
    }

    func deviceID() -> String? {
        session?.deviceID
    }

    func applyRefreshedSession(
        user: User,
        deviceID: String,
        accessToken: String,
        expiresAt: Date,
        expectedLifecycleVersion: Int
    ) -> SessionRefreshApplyResult {
        if lifecycleVersion == expectedLifecycleVersion {
            if let current = session {
                guard current.user.id == user.id, current.deviceID == deviceID else { return .changed }
                session = AuthSession(user: current.user, deviceID: current.deviceID, accessToken: accessToken, expiresAt: expiresAt)
            } else {
                lifecycleVersion += 1
                session = AuthSession(user: user, deviceID: deviceID, accessToken: accessToken, expiresAt: expiresAt)
            }
            return .applied
        }

        if session?.user.id == user.id,
           session?.deviceID == deviceID,
           session?.accessToken == accessToken {
            return .alreadyApplied
        }
        return .changed
    }

    func clear() {
        lifecycleVersion += 1
        session = nil
    }
}
