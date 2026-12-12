import Foundation
import XCTest

@testable import AvenKit

final class EssentialAddressTests: XCTestCase {
    @MainActor
    func testLocationSubmissionOpensANewTabWithoutChangingEssentialOrItsLivePage() throws {
        for search in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("workspace.json")
            let store = AvenStore(engine: nil, stateURL: state)
            defer { store.shutdown() }
            store.navigate("https://example.test/home")
            let id = try XCTUnwrap(store.selectedTab?.id)
            XCTAssertTrue(store.placeTab(id, in: .essentials))
            let page = TestPage(id.uuidString)
            page.url = URL(string: "https://example.test/inside")
            store.pages[id] = page
            store.pageDidChange(id.uuidString)
            let original = try XCTUnwrap(store.tab(id))
            store.showCommandBar(editCurrent: true)
            XCTAssertTrue(store.commandBarEditsCurrentTab, "Keep the current address available for copying")
            if search { store.search("essential navigation") } else { store.navigate("https://example.test/manual") }

            XCTAssertEqual(store.tab(id), original)
            XCTAssertTrue(store.pages[id] === page)
            XCTAssertEqual(page.url, original.url)
            XCTAssertEqual(store.space.tabs.count, 2)
            XCTAssertNotEqual(store.selectedTab?.id, id)
            XCTAssertFalse(try XCTUnwrap(store.selectedTab).pinned)
            XCTAssertFalse(try XCTUnwrap(store.selectedTab).isEssential)
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    @MainActor
    func testOrdinaryAndPinnedAddressEditingStillNavigatesInPlace() throws {
        for pin in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { store.shutdown() }
            store.navigate("https://example.test/home")
            let id = try XCTUnwrap(store.selectedTab?.id)
            if pin { XCTAssertTrue(store.placeTab(id, in: .pins)) }
            store.showCommandBar(editCurrent: true)
            store.navigate("https://example.test/manual")
            XCTAssertEqual(store.selectedTab?.id, id)
            XCTAssertEqual(store.selectedTab?.url.path, "/manual")
            XCTAssertEqual(store.space.tabs.count, 1)
        }
    }
}
