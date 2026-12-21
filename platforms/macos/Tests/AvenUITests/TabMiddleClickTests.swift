import AppKit
import AvenKit
import XCTest

@testable import AvenUI

@MainActor
final class TabMiddleClickTests: XCTestCase {
    private func withTabs(_ run: (AvenStore, [UUID]) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for suffix in ["one", "two", "three"] { store.navigate("https://example.test/" + suffix) }
        let ids = store.space.tabs.map(\.id)
        XCTAssertEqual(ids.count, 3)
        try run(store, ids)
        try store.workspace.validate()
    }

    func testOnlyTheMiddleButtonRecognizesASingleClick() {
        let gesture = TabMiddleClick.recognizer()
        XCTAssertEqual(gesture.buttonMask, 4)
        XCTAssertEqual(gesture.numberOfClicksRequired, 1)
    }

    func testBackgroundClickClosesOnlyThePointedTab() throws {
        try withTabs { store, ids in
            store.selectSidebarTab(ids[0], individual: true)
            store.selectSidebarTab(ids[1], individual: true)
            let click = TabMiddleClick(store: store, id: ids[0])
            click.close()
            XCTAssertEqual(store.selectedTab?.id, ids[2])
            XCTAssertEqual(store.space.tabs.map(\.id), Array(ids.dropFirst()))
            XCTAssertEqual(store.workspace.archivedTabs?.last?.tab.id, ids[0])
            let closed = store.workspace
            click.close()
            TabMiddleClick(store: store, id: ids[1], enabled: false).close()
            XCTAssertEqual(store.workspace, closed)
        }
    }

    func testSplitClickLeavesTheOtherPaneAndActiveTab() throws {
        try withTabs { store, ids in
            store.applySplit(Array(ids.prefix(2)), layout: .automatic(tileCount: 2), focus: ids[0])
            store.selectTab(ids[2])
            TabMiddleClick(store: store, id: ids[1]).close()
            XCTAssertTrue(store.space.splits.isEmpty)
            XCTAssertEqual(store.space.tabs.map(\.id), [ids[0], ids[2]])
            XCTAssertEqual(store.selectedTab?.id, ids[2])
        }
    }

    func testCloseRespectsPageVetoAndKeepsSavedPins() throws {
        try withTabs { store, ids in
            for (index, id) in ids.enumerated() {
                if index == 0 { store.togglePin(id) }
                if index == 1 { store.placeTab(id, in: .essentials) }
                let page = QuickViewTestPage(id.uuidString)
                page.requiresCloseConfirmation = true
                store.pages[id] = page
                let click = TabMiddleClick(store: store, id: id)
                page.allowsClose = false
                click.close()
                XCTAssertTrue(store.pages[id] === page)
                page.allowsClose = true
                click.close()
                XCTAssertNil(store.pages[id])
                if index < 2 {
                    click.close()
                    XCTAssertEqual(store.tab(id)?.pinned, true)
                    XCTAssertEqual(store.tab(id)?.isEssential, index == 1)
                } else {
                    XCTAssertNil(store.tab(id))
                }
            }
        }
    }
}
