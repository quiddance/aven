import AvenCore
import XCTest
@testable import AvenKit

final class ProtectedBrowsingTests: XCTestCase {
    @MainActor
    func testNoAuthenticationOnlyFallbackWhenTheVaultBackendIsUnavailable() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let protected = await store.protectSpace(store.space.id, method: .password, secret: "123456")
        XCTAssertFalse(protected); XCTAssertEqual(store.workspace, before)
        var sealed = before
        sealed.spaces[0].protection = .init(method: .password, storageVersion: 2)
        sealed.version = 3; store.workspace = sealed
        let opened = await store.unlockSpace(store.space.id, secret: "123456")
        XCTAssertFalse(opened); XCTAssertTrue(store.isSpaceLocked(store.space.id))
        let removed = await store.removeSpaceProtection(store.space.id, secret: "123456")
        XCTAssertFalse(removed); XCTAssertNotNil(store.space.protection)
    }
}
