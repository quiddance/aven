import AvenCore
import XCTest
@testable import AvenKit

final class FolderDisclosureStoreTests: XCTestCase {
    @MainActor
    func testSelectionRetainsOtherOpenPinsAndCloseVetoPreservesPartialDisclosure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let ids = configure(store)
        // Command-bar matches and preview rows both use this selection entry point.
        store.selectTab(ids[0]); store.selectTab(ids[2]); store.selectTab(ids[3])
        let page = try XCTUnwrap(store.pages[ids[0]] as? TestPage)
        XCTAssertTrue(store.space.folders[0].collapsed)
        XCTAssertEqual(store.sidebarTabIDs, [ids[0], ids[2], ids[3]])
        store.selectSidebarTab(ids[0], range: true)
        XCTAssertEqual(store.selectedSidebarTabIDs, [ids[0], ids[2], ids[3]])
        store.performCommand(.tab1)
        XCTAssertEqual(store.selectedTab?.id, ids[0])
        store.toggleFolder(store.space.folders[0].id)
        XCTAssertEqual(store.sidebarTabIDs, ids)
        XCTAssertNil(store.pages[ids[1]], "Expanding must not load unopened siblings")
        store.toggleFolder(store.space.folders[0].id)
        XCTAssertEqual(store.sidebarTabIDs, [ids[0], ids[2], ids[3]])
        XCTAssertTrue(store.pages[ids[0]] === page)
        page.allowsClose = false
        store.closeTab(ids[0])
        XCTAssertTrue(store.sidebarTabIDs.contains(ids[0]))
        page.allowsClose = true
        store.closeTab(ids[0])
        XCTAssertFalse(store.sidebarTabIDs.contains(ids[0]))
        XCTAssertNotNil(store.tab(ids[0]), "Closing a regular pin keeps its saved entry")
        XCTAssertTrue(store.sidebarTabIDs.contains(ids[2]))
        XCTAssertTrue(store.space.folders[0].collapsed)
    }

    @MainActor
    func testPendingOpenAppearsAndCancellationOrFailureRemovesIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let ids = configure(store)
        store.selectTab(ids[3])
        engine.deferred = true
        store.selectTab(ids[0])
        XCTAssertTrue(store.openSidebarTabIDs(in: store.space).contains(ids[0]))
        let completion = try XCTUnwrap(engine.pending), page = try XCTUnwrap(engine.page)
        store.selectTab(ids[3]); store.closeTab(ids[0])
        XCTAssertFalse(store.openSidebarTabIDs(in: store.space).contains(ids[0]))
        completion(page, nil)
        XCTAssertNil(store.pages[ids[0]])
        store.selectTab(ids[1])
        XCTAssertTrue(store.sidebarTabIDs.contains(ids[1]))
        try XCTUnwrap(engine.pending)(nil, "Page unavailable")
        XCTAssertFalse(store.sidebarTabIDs.contains(ids[1]))
        store.workspace.spaces[0].protection = .init(method: .password, storageVersion: 2)
        XCTAssertTrue(store.openSidebarTabIDs(in: store.space).isEmpty)
    }

    @MainActor
    private func configure(_ store: AvenStore) -> [UUID] {
        var folder = AvenFolder(name: "Projects")
        folder.collapsed = true
        store.workspace.spaces[0].folders = [folder]
        store.workspace.spaces[0].tabs = (0..<4).map { index in
            var tab = AvenTab(url: URL(string: "https://example.test/\(index)")!, pinned: index < 3)
            if index < 3 { tab.folderID = folder.id }
            return tab
        }
        return store.space.tabs.map(\.id)
    }
}
