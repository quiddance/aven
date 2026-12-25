import AppKit
import XCTest
@testable import AvenKit

final class PageLinkStoreTests: XCTestCase {
    @MainActor
    func testCopyInSplitUsesTheFocusedPaneAndKeepsStoredURLs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let board = NSPasteboard.withUniqueName()
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("state.json"), pasteboard: board)
        defer {
            store.shutdown()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        let url = "https://example.test/first?utm_source=x&id=5#note"
        store.navigate(url)
        let first = try XCTUnwrap(store.selectedTab?.id)
        store.navigate("https://example.test/other?fbclid=123")
        let second = try XCTUnwrap(store.selectedTab?.id)
        store.openInSplit(first)
        XCTAssertEqual(store.space.splitTabIDs?.count, 2)
        store.performCommand(.copyURL)
        XCTAssertEqual(board.string(forType: .string), "https://example.test/first?id=5#note")
        XCTAssertEqual(store.toast?.message, "Clean link copied")
        store.performCommand(.copyExactURL)
        XCTAssertEqual(board.string(forType: .string), url)
        XCTAssertEqual(store.toast?.message, "Exact URL copied")
        store.copyLink(second)
        XCTAssertEqual(board.string(forType: .string), "https://example.test/other")
        XCTAssertEqual(store.selectedTab?.id, first)
        XCTAssertEqual(store.selectedTab?.url.absoluteString, url)
        store.closeTab(second)
        let count = board.changeCount
        store.copyLink(second, format: .copyExactURL)
        XCTAssertEqual(board.changeCount, count)
    }
}
