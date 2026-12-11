import AvenBridge
import AvenCore
import XCTest

@testable import AvenKit

@MainActor
private final class StorageSessionEngine: TestEngine {
    var supportsEncryptedProfileStorage: Bool { true }
    var profileStorageRoot: URL? { FileManager.default.temporaryDirectory }
    var acceptsForget = true
    func forgetEncryptedProfile(_ identifier: String) -> Bool { acceptsForget }
}

@MainActor
final class SpaceStorageSessionTests: XCTestCase {
    func testOneSDKOwnerIsSharedByUnlockSettingsAndCredentialChanges() throws {
        let engine = StorageSessionEngine()
        let storage = try XCTUnwrap(
            SpaceStorage(
                engine: engine,
                workspace: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent("workspace.json")))
        var space = AvenSpace(name: "Synthetic", profileID: UUID())
        space.protection = .init(method: .password, storageVersion: 2)
        let first = try storage.vault(space)
        XCTAssertTrue(first === (try storage.vault(space)))
        let credential = try XCTUnwrap(space.protection?.credentialID)
        space.protection = .init(method: .deviceOwner, credentialID: credential, storageVersion: 2)
        XCTAssertTrue(first === (try storage.vault(space)))
        XCTAssertTrue(storage.sessions.isEmpty)
        storage.shutdown()
        XCTAssertThrowsError(try storage.vault(space))
    }

    func testOwnerCannotCrossSpaceOrEnrollmentAndIsReleasedOnlyAfterNativeForget() throws {
        let engine = StorageSessionEngine()
        let storage = try XCTUnwrap(
            SpaceStorage(
                engine: engine,
                workspace: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent("workspace.json")))
        var space = AvenSpace(name: "Synthetic", profileID: UUID())
        space.protection = .init(method: .password, storageVersion: 2)
        let first = try storage.vault(space)
        var otherSpace = AvenSpace(name: "Other", profileID: space.profileID)
        otherSpace.protection = space.protection
        XCTAssertThrowsError(try storage.vault(otherSpace))
        var otherEnrollment = space
        otherEnrollment.protection = .init(method: .password, storageVersion: 2)
        XCTAssertThrowsError(try storage.vault(otherEnrollment))
        engine.acceptsForget = false
        XCTAssertFalse(storage.engineForget(space.profileID))
        XCTAssertTrue(first === (try storage.vault(space)))
        engine.acceptsForget = true
        XCTAssertTrue(storage.engineForget(space.profileID))
        XCTAssertFalse(first === (try storage.vault(space)))
        storage.shutdown()
    }
}
