import XCTest

@testable import AvenKit

final class DeveloperPaneModeTests: XCTestCase {
    @MainActor
    func testSplitPanesKeepIndependentDeveloperModeOverrides() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("http://localhost:5173/")
        let local = try XCTUnwrap(store.selectedTab?.id)
        store.navigate("https://example.com/")
        let remote = try XCTUnwrap(store.selectedTab?.id)
        store.applySplit([local, remote], layout: .sideBySide, focus: remote)
        XCTAssertTrue(store.developerMode(for: local))
        XCTAssertFalse(store.developerMode(for: remote))
        store.performCommand(.developerMode)
        store.selectTab(local)
        store.performCommand(.developerMode)
        XCTAssertFalse(store.developerMode(for: local))
        XCTAssertTrue(store.developerMode(for: remote))
        store.selectTab(remote)
        XCTAssertTrue(store.developerMode)
        XCTAssertFalse(store.developerMode(for: UUID()))
    }
}
