import Foundation
import XCTest

@testable import AvenKit

@MainActor
final class SpaceSelectionSaveTests: XCTestCase {
    func testOrderedSpaceSelectionWritesPreserveNewerEditsAndFlushOnShutdown() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: url, monitorDownloadFiles: false)
        try store.completeOnboarding()
        let windows = RegularWindows(primary: store)
        defer { withExtendedLifetime(windows) {} }
        let first = store.space.id
        let second = AvenSpace(name: "Second", profileID: store.space.profileID)
        store.workspace.spaces.append(second)
        store.selectSidebarSpace(second.id)
        XCTAssertEqual(store.space.id, second.id)
        XCTAssertEqual(try Workspace.load(from: url).selectedSpaceID, second.id)
        for id in [first, second.id, first] { store.selectSidebarSpace(id) }
        store.workspace.spaces[0].name = "Edited"
        store.persist()
        XCTAssertEqual(try Workspace.load(from: url), store.workspace)
        store.selectSidebarSpace(second.id)
        store.shutdown()
        let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.selectedSpaceID, second.id)
        XCTAssertEqual(saved.spaces[0].name, "Edited")
    }

    func testFailedSelectionWriteReportsOnMainActor() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: directory)
        let failed = expectation(description: "Workspace failure")
        try Workspace().saveDeferred(to: directory.appendingPathComponent("workspace.json")) { _ in
            MainActor.assertIsolated()
            failed.fulfill()
        }
        await fulfillment(of: [failed], timeout: 3)
    }
}
