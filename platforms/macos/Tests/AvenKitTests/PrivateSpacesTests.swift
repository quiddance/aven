import AvenCore
import CustosMac
import LocalAuthentication
import XCTest
@testable import AvenKit

final class PrivateSpacesTests: XCTestCase {
    @MainActor
    func testProvedMethodChangeCanBypassStaleDeviceHintButCannotReuseOldGrant() async {
        let access = PrivateSpaces(deviceAvailable: { false })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        let old = SpaceProtectionSettings(method: .deviceOwner, storageVersion: 2)
        space.protection = old
        let replacement = SpaceProtectionSettings(method: .password, credentialID: old.credentialID, storageVersion: 2)
        let accepted = await access.unlock(
            space, secret: "123456", authenticationMethod: .password,
            preparing: { _ in replacement })
        XCTAssertTrue(accepted)
        XCTAssertFalse(access.isUnlocked(space))
        space.protection = replacement
        XCTAssertTrue(access.isUnlocked(space))
        access.revokeGrant(space.id)
        XCTAssertFalse(access.isUnlocked(space))
    }

    @MainActor
    func testVaultPreparationIsRequiredAndSurvivesFocusChanges() async throws {
        let access = PrivateSpaces(deviceAvailable: { true }, hardwareAvailable: { true })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        let protection = SpaceProtectionSettings(method: .password, storageVersion: 2)
        let denied = await access.enroll(space, protection: protection, secret: "123456")
        XCTAssertFalse(denied)
        var continuation: CheckedContinuation<Void, Never>?
        let enrollment = Task {
            await access.enroll(
                space, protection: protection, secret: "123456",
                preparing: { _ in
                    await withCheckedContinuation { continuation = $0 }
                })
        }
        for _ in 0..<200 where continuation == nil { await Task.yield() }
        let waiting = try XCTUnwrap(continuation)
        access.applicationResignedActive(); waiting.resume()
        let accepted = await enrollment.value
        XCTAssertTrue(accepted)
        space.protection = protection
        XCTAssertTrue(access.isUnlocked(space))
        access.lockAll()
        let noVault = await access.unlock(space, secret: "123456")
        XCTAssertFalse(noVault)
        XCTAssertFalse(access.isUnlocked(space))
    }

    @MainActor
    func testLockCancelsPreparationAndRejectsLateGrant() async throws {
        let access = PrivateSpaces(deviceAvailable: { true })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        space.protection = .init(method: .deviceOwner, storageVersion: 2)
        let protection = try XCTUnwrap(space.protection)
        var continuation: CheckedContinuation<Void, Never>?
        var cancelled = false
        let request = Task {
            await access.unlock(
                space, secret: "",
                preparing: { _ in
                    await withCheckedContinuation { continuation = $0 }
                    cancelled = Task.isCancelled
                    return protection
                })
        }
        for _ in 0..<200 where continuation == nil { await Task.yield() }
        let waiting = try XCTUnwrap(continuation)
        access.lockAll(); waiting.resume()
        let accepted = await request.value
        XCTAssertFalse(accepted); XCTAssertTrue(cancelled); XCTAssertFalse(access.isUnlocked(space))
    }

    @MainActor
    func testDeviceContextIsFreshUnevaluatedAndCancelledBeforeAnyLaterKeyOperation() async throws {
        let access = PrivateSpaces(deviceAvailable: { true })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        space.protection = .init(method: .deviceOwner, storageVersion: 2)
        let accepted = await access.unlock(
            space, secret: "",
            preparing: { factory in
                let first = try XCTUnwrap(factory())
                let second = try XCTUnwrap(factory())
                XCTAssertFalse(first === second)
                XCTAssertEqual(first.localizedReason, "Unlock the private Space “Fixture”")
                access.lockAll()
                XCTAssertNil(factory())
                return space.protection
            })
        XCTAssertFalse(accepted); XCTAssertFalse(access.isUnlocked(space)); XCTAssertNil(access.pendingSpace)
    }

    @MainActor
    func testParentCancellationRejectsAnIgnoringWorkerAndItsLaterContext() async throws {
        let access = PrivateSpaces(deviceAvailable: { true })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        space.protection = .init(method: .deviceOwner, storageVersion: 2)
        var continuation: CheckedContinuation<Void, Never>?
        let request = Task {
            await access.unlock(
                space, secret: "",
                preparing: { factory in
                    await withCheckedContinuation { continuation = $0 }
                    XCTAssertNil(factory())
                    return space.protection
                })
        }
        for _ in 0..<200 where continuation == nil { await Task.yield() }
        let waiting = try XCTUnwrap(continuation)
        request.cancel(); waiting.resume()
        let accepted = await request.value
        XCTAssertFalse(accepted); XCTAssertFalse(access.isUnlocked(space))
    }

    @MainActor
    func testGrantBindsExactSpaceProfileAndEnrollment() async {
        let access = PrivateSpaces(deviceAvailable: { true }, hardwareAvailable: { true })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        let protection = SpaceProtectionSettings(method: .deviceOwner, storageVersion: 2)
        let accepted = await access.enroll(space, protection: protection, secret: "", preparing: { _ in })
        XCTAssertTrue(accepted); space.protection = protection
        XCTAssertTrue(access.isUnlocked(space))
        var changed = space; changed.profileID = UUID(); XCTAssertFalse(access.isUnlocked(changed))
        changed = space; changed.protection = .init(method: .deviceOwner, storageVersion: 2)
        XCTAssertFalse(access.isUnlocked(changed))
        access.lockAll(); XCTAssertFalse(access.isUnlocked(space))
    }

    @MainActor
    func testUnavailableSecureDeviceCustodyAndPreparationFailureStayLocked() async {
        let access = PrivateSpaces(
            deviceAvailable: { true }, deviceStorageAvailable: { false })
        var space = AvenSpace(name: "Fixture", profileID: UUID())
        space.protection = .init(method: .deviceOwner, storageVersion: 2)
        let accepted = await access.unlock(space, secret: "", preparing: { _ in space.protection })
        XCTAssertFalse(accepted); XCTAssertFalse(access.isUnlocked(space)); XCTAssertNotNil(access.failure)
        let password = PrivateSpaces(deviceAvailable: { false })
        space.protection = .init(method: .password, storageVersion: 2)
        let failed = await password.unlock(
            space, secret: "123456", preparing: { _ in throw SpaceStorageError.invalidData })
        XCTAssertFalse(failed); XCTAssertFalse(password.isUnlocked(space))
    }

    @MainActor
    func testPortableEnrollmentRequiresExplicitChoiceStrongPasswordAndNoHardware() async throws {
        let space = AvenSpace(name: "Fixture", profileID: UUID())
        let password = "correct music notes"
        let portable = SpaceProtectionSettings(method: .password, storageVersion: 2, portablePassword: true)
        let hardware = SpaceProtectionSettings(method: .password, storageVersion: 2)
        let device = SpaceProtectionSettings(method: .deviceOwner, storageVersion: 2, portablePassword: true)
        let access = PrivateSpaces(deviceAvailable: { false }, hardwareAvailable: { false })
        let supported = PrivateSpaces(deviceAvailable: { true }, hardwareAvailable: { true })
        for (manager, protection, secret) in [
            (access, hardware, password), (supported, portable, password), (access, portable, "123456789012"),
            (access, portable, "too short"), (access, device, password),
        ] {
            let accepted = await manager.enroll(space, protection: protection, secret: secret) { _ in
                XCTFail("Invalid enrollment reached storage")
            }
            XCTAssertFalse(accepted)
        }
        let enrolled = await access.enroll(space, protection: portable, secret: password) { _ in }
        XCTAssertTrue(enrolled)
        var saved = space
        saved.protection = try JSONDecoder().decode(SpaceProtectionSettings.self, from: JSONEncoder().encode(portable))
        XCTAssertTrue(access.isUnlocked(saved))
        saved.protection = .init(method: .password, credentialID: portable.credentialID, storageVersion: 2)
        XCTAssertFalse(access.isUnlocked(saved))
        XCTAssertFalse(
            try JSONDecoder().decode(SpaceProtectionSettings.self, from: JSONEncoder().encode(hardware))
                .portablePassword)
    }

    @MainActor
    func testSecretPolicyComesFromTheSharedCore() {
        for value in ["123456", "123456789012", "eight characters"] {
            XCTAssertTrue(PrivateSpaces.acceptsSecret(value))
        }
        for value in ["", "12345", "1234567890123", "short"] { XCTAssertFalse(PrivateSpaces.acceptsSecret(value)) }
    }
}
