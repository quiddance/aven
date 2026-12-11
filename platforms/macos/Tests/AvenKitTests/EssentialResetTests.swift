import Foundation
import XCTest

@testable import AvenKit

final class EssentialResetTests: XCTestCase {
    @MainActor
    func testResetSelectsEssentialAndPreservesItsPageAndSavedAddress() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: state)
        defer { store.shutdown() }
        store.navigate("https://example.test/home")
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(id, in: .essentials))
        store.renameTab(id, name: "Work")
        let saved = try XCTUnwrap(store.tab(id)?.pinnedURL)
        let away = try XCTUnwrap(URL(string: "https://example.test/settings"))
        let page = TestPage(id.uuidString)
        page.url = away
        page.title = "Settings"
        store.pages[id] = page
        store.pageDidChange(id.uuidString)
        store.navigate("https://example.test/other")
        let order = store.space.tabs.map(\.id)
        XCTAssertNotEqual(store.selectedTab?.id, id)
        XCTAssertTrue(try XCTUnwrap(store.tab(id)).isAwayFromPinnedURL)

        store.returnToPinnedURL(id)

        XCTAssertEqual(store.selectedTab?.id, id)
        XCTAssertTrue(store.pages[id] === page)
        XCTAssertEqual(page.url, saved)
        XCTAssertEqual(store.tab(id)?.url, away, "Wait for native navigation before updating the current address")
        store.pageDidChange(id.uuidString)
        XCTAssertFalse(try XCTUnwrap(store.tab(id)).isAwayFromPinnedURL)
        XCTAssertEqual(store.tab(id)?.pinnedURL, saved)
        XCTAssertEqual(store.tab(id)?.customTitle, "Work")
        XCTAssertTrue(try XCTUnwrap(store.tab(id)).isEssential)
        XCTAssertEqual(store.space.tabs.map(\.id), order)
        XCTAssertTrue(store.workspace.archivedTabs?.isEmpty ?? true)

        store.pages.removeValue(forKey: id)
        store.workspace.spaces[0].tabs[0].url = away
        store.returnToPinnedURL(id)

        XCTAssertEqual(store.selectedTab?.id, id)
        XCTAssertEqual(store.tab(id)?.url, saved)
        XCTAssertEqual(store.tab(id)?.pinnedURL, saved)
        XCTAssertTrue(try XCTUnwrap(store.tab(id)).isEssential)
        XCTAssertEqual(store.space.tabs.map(\.id), order)
        XCTAssertEqual(try Workspace.load(from: state), store.workspace)
    }
}
