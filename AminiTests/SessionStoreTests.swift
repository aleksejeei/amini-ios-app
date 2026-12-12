import Foundation
import XCTest
@testable import Amini

final class SessionStoreTests: XCTestCase {
    func testInitialRefreshApplicationIsIdempotentForSharedRefreshResponse() async {
        let store = SessionStore()
        let user = makeUser()
        let version = await store.sessionLifecycleVersion()
        let expiresAt = Date().addingTimeInterval(900)

        let first = await store.applyRefreshedSession(
            user: user,
            deviceID: "device",
            accessToken: "token",
            expiresAt: expiresAt,
            expectedLifecycleVersion: version
        )
        let second = await store.applyRefreshedSession(
            user: user,
            deviceID: "device",
            accessToken: "token",
            expiresAt: expiresAt,
            expectedLifecycleVersion: version
        )

        let accessToken = await store.accessToken()
        XCTAssertEqual(first, .applied)
        XCTAssertEqual(second, .alreadyApplied)
        XCTAssertEqual(accessToken, "token")
    }

    func testRefreshApplicationIsRejectedAfterLifecycleChange() async {
        let store = SessionStore()
        let user = makeUser()
        let initialVersion = await store.sessionLifecycleVersion()
        await store.setSession(AuthSession(user: user, deviceID: "device", accessToken: "new-login-token", expiresAt: Date()))

        let result = await store.applyRefreshedSession(
            user: user,
            deviceID: "device",
            accessToken: "stale-token",
            expiresAt: Date().addingTimeInterval(900),
            expectedLifecycleVersion: initialVersion
        )

        let accessToken = await store.accessToken()
        XCTAssertEqual(result, .changed)
        XCTAssertEqual(accessToken, "new-login-token")
    }

    func testExistingSessionRefreshKeepsIdentityAndUpdatesToken() async {
        let store = SessionStore()
        let user = makeUser()
        await store.setSession(AuthSession(user: user, deviceID: "device", accessToken: "old", expiresAt: Date()))
        let version = await store.sessionLifecycleVersion()

        let result = await store.applyRefreshedSession(
            user: user,
            deviceID: "device",
            accessToken: "new",
            expiresAt: Date().addingTimeInterval(900),
            expectedLifecycleVersion: version
        )

        let storedUserID = await store.user()?.id
        let storedDeviceID = await store.deviceID()
        let accessToken = await store.accessToken()
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(storedUserID, user.id)
        XCTAssertEqual(storedDeviceID, "device")
        XCTAssertEqual(accessToken, "new")
    }

    private func makeUser() -> User {
        User(id: "user", username: "user", online: false, createdAt: nil)
    }
}
