import XCTest
@testable import AvenKit

@MainActor
final class SplitSizingStoreTests: XCTestCase {
    func testResizePersistsWithoutReplacingPagesOrChangingFocusAndRefusesLockedOrStaleGroups() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("workspace.json")
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        store.navigate("https://example.test/first")
        let first = try XCTUnwrap(store.selectedTab?.id)
        store.navigate("https://example.test/second")
        let second = try XCTUnwrap(store.selectedTab?.id)
        store.addTabToSplit(first)
        let split = try XCTUnwrap(store.space.activeSplit)
        let pages = store.pages
        let selected = store.selectedTab?.id
        let sizing = SplitSizing(primary: 0.35)
        XCTAssertTrue(store.resizeSplit(split.id, sizing: sizing))
        XCTAssertEqual(store.selectedTab?.id, selected)
        XCTAssertEqual(store.space.activeSplit?.sizing, sizing)
        XCTAssertTrue(store.pages[first] === pages[first])
        XCTAssertTrue(store.pages[second] === pages[second])
        XCTAssertEqual(try Workspace.load(from: file).spaces[0].activeSplit?.sizing, sizing)
        XCTAssertFalse(store.resizeSplit(UUID(), sizing: sizing))
        XCTAssertFalse(store.resizeSplit(split.id, sizing: SplitSizing(primary: 0)))
        XCTAssertTrue(store.resizeSplit(split.id, sizing: SplitSizing()))
        XCTAssertNil(store.space.activeSplit?.sizing)
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertFalse(store.resizeSplit(split.id, sizing: sizing))
        XCTAssertNil(store.workspace.spaces[0].activeSplit?.sizing)
    }
}
