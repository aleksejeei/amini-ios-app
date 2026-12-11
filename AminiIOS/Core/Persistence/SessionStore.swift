import Foundation

actor SessionStore {
    private var session: AuthSession?

    func setSession(_ session: AuthSession) {
        self.session = session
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

    func updateAccessToken(_ token: String, expiresAt: Date) {
        guard let current = session else { return }
        session = AuthSession(user: current.user, deviceID: current.deviceID, accessToken: token, expiresAt: expiresAt)
    }

    func clear() {
        session = nil
    }
}
