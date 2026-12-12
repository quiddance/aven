import AvenCore
import XCTest
@testable import AvenKit

final class PrivateSpaceCreationTests: XCTestCase {
    @MainActor
    func testCreationRefusesAnUnavailableEncryptedBackendWithoutChangingWorkspace() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let created = await store.addPrivateSpace(id: UUID(), name: "Fixture", method: .password, secret: "123456")
        XCTAssertFalse(created); XCTAssertEqual(store.workspace, before)
        XCTAssertNil(store.privateSpaces.pendingSpace)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("PrivateSpaces").path))
    }
    @MainActor
    func testASecondaryWindowCannotCreateAnUnencryptedPrivateProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let child = store.makeRegularWindowStore()
        defer { child.shutdown(); store.shutdown() }
        let before = store.workspace
        let created = await child.addPrivateSpace(id: UUID(), name: "Fixture", method: .password, secret: "123456")
        XCTAssertFalse(created); XCTAssertEqual(store.workspace, before); XCTAssertEqual(child.workspace, before)
    }
}
