import Foundation
import XCTest
@testable import Amini

final class AppLockStoreTests: XCTestCase {
    func testPasscodeFormatAcceptsOnlySixASCIIDigits() {
        XCTAssertTrue(AppLockFormat.isValid("123456"))
        XCTAssertFalse(AppLockFormat.isValid("12345"))
        XCTAssertFalse(AppLockFormat.isValid("1234567"))
        XCTAssertFalse(AppLockFormat.isValid("12345a"))
        XCTAssertFalse(AppLockFormat.isValid("١٢٣٤٥٦"))
        XCTAssertEqual(AppLockFormat.sanitized("a123456789"), "123456")
    }

    func testEnableDoesNotLockCurrentSessionButLocksColdStart() async throws {
        let keychain = KeychainStore(service: "amini-applock-tests-\(UUID().uuidString)")
        let store = await AppLockStore(keychain: keychain)

        try await store.enable(passcode: "123456")
        var state = await store.state
        XCTAssertTrue(state.isEnabled)
        XCTAssertFalse(state.isLocked)

        let restarted = await AppLockStore(keychain: keychain)
        state = await restarted.state
        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.isLocked)
        try await restarted.unlock(passcode: "123456")
        state = await restarted.state
        XCTAssertFalse(state.isLocked)
    }

    func testIncorrectPasscodeFailsAndCorrectPasscodeResetsFailureCount() async throws {
        let keychain = KeychainStore(service: "amini-applock-tests-\(UUID().uuidString)")
        let store = await AppLockStore(keychain: keychain)
        try await store.enable(passcode: "123456")
        let restarted = await AppLockStore(keychain: keychain)

        do {
            try await restarted.unlock(passcode: "000000")
            XCTFail("Incorrect passcode must be rejected")
        } catch {
            XCTAssertEqual(error as? AppLockError, .incorrectPasscode)
        }
        var state = await restarted.state
        XCTAssertEqual(state.failedAttempts, 1)
        XCTAssertTrue(state.isLocked)

        try await restarted.unlock(passcode: "123456")
        state = await restarted.state
        XCTAssertEqual(state.failedAttempts, 0)
        XCTAssertFalse(state.isLocked)
    }

    func testFifthIncorrectAttemptStartsPersistentTemporaryLockout() async throws {
        let keychain = KeychainStore(service: "amini-applock-tests-\(UUID().uuidString)")
        let store = await AppLockStore(keychain: keychain)
        try await store.enable(passcode: "123456")
        let restarted = await AppLockStore(keychain: keychain)

        for _ in 0..<5 {
            do {
                try await restarted.unlock(passcode: "000000")
                XCTFail("Incorrect passcode must be rejected")
            } catch {
                XCTAssertNotNil(error as? AppLockError)
            }
        }

        var state = await restarted.state
        XCTAssertEqual(state.failedAttempts, 5)
        XCTAssertNotNil(state.lockoutUntil)

        let restartedDuringLockout = await AppLockStore(keychain: keychain)
        state = await restartedDuringLockout.state
        XCTAssertEqual(state.failedAttempts, 5)
        XCTAssertNotNil(state.lockoutUntil)

        do {
            try await restartedDuringLockout.unlock(passcode: "123456")
            XCTFail("Correct passcode must wait until lockout expires")
        } catch {
            XCTAssertEqual(error as? AppLockError, .lockedOut)
        }
    }

    func testChangePasscodeRequiresCurrentPasscodeAndUpdatesVerifier() async throws {
        let keychain = KeychainStore(service: "amini-applock-tests-\(UUID().uuidString)")
        let store = await AppLockStore(keychain: keychain)
        try await store.enable(passcode: "123456")
        try await store.verifyCurrentPasscode("123456")

        do {
            try await store.changePasscode(currentPasscode: "000000", newPasscode: "654321")
            XCTFail("Incorrect current passcode must be rejected")
        } catch {
            XCTAssertEqual(error as? AppLockError, .incorrectPasscode)
        }

        try await store.changePasscode(currentPasscode: "123456", newPasscode: "654321")
        let restarted = await AppLockStore(keychain: keychain)
        do {
            try await restarted.unlock(passcode: "123456")
            XCTFail("Previous passcode must stop working")
        } catch {
            XCTAssertEqual(error as? AppLockError, .incorrectPasscode)
        }
        try await restarted.unlock(passcode: "654321")
        let state = await restarted.state
        XCTAssertFalse(state.isLocked)
    }

    func testDisableRequiresCurrentPasscode() async throws {
        let keychain = KeychainStore(service: "amini-applock-tests-\(UUID().uuidString)")
        let store = await AppLockStore(keychain: keychain)
        try await store.enable(passcode: "123456")

        do {
            try await store.disable(passcode: "000000")
            XCTFail("Incorrect passcode must not disable app lock")
        } catch {
            XCTAssertEqual(error as? AppLockError, .incorrectPasscode)
        }
        var state = await store.state
        XCTAssertTrue(state.isEnabled)

        try await store.disable(passcode: "123456")
        state = await store.state
        XCTAssertFalse(state.isEnabled)
        XCTAssertFalse(state.isLocked)

        let restarted = await AppLockStore(keychain: keychain)
        state = await restarted.state
        XCTAssertFalse(state.isEnabled)
        XCTAssertFalse(state.isLocked)
    }
}
