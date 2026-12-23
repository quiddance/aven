import AvenCore
import Foundation
import XCTest

final class ArchivedCommandTests: XCTestCase {
    func testLimitAppliesOnlyAfterProfileMatchingAndDestinationExclusions() throws {
        let profile = UUID()
        let space = UUID()
        func record(_ path: String, owner: UUID? = nil) throws -> ArchivedTab {
            let url = try XCTUnwrap(URL(string: "https://example.test/\(path)"))
            return ArchivedTab(tab: AvenTab(url: url, title: "Article"), spaceID: space, profileID: owner ?? profile)
        }
        let expected = try (1...5).map { try record(String($0)) }
        let newer = try [
            record("other", owner: UUID()), record("excluded"), record("open"), record("history"),
            record("1?utm_source=test"), record("1"),
        ]
        let archive = [try record("older")] + expected.reversed() + newer
        let history = try XCTUnwrap(HistoryMatch(snapshot: ["url": newer[3].tab.url.absoluteString, "visited": 1.0]))
        let matches = CommandBarResult.closedTabCandidates(matching: " ARTICLE ", in: archive, profileID: profile)
        let rows = CommandBarResult.matches(
            tabs: [newer[2].tab], history: [history], closedTabs: matches, suggestions: [],
            excluding: [newer[1].tab.url])
        let closed = [try XCTUnwrap(newer.last).tab] + expected.dropFirst().map(\.tab)
        XCTAssertEqual(rows, [.tab(newer[2].tab), .history(history)] + closed.map(CommandBarResult.closed))
    }

    func testQuickViewInAnotherWindowProtectsSourceUntilThatWindowCloses() throws {
        let workspace = Workspace()
        let session = BrowserSession<UUID>(workspace: workspace)
        let child = session.openWindow(selection: workspace)
        let previews = try XCTUnwrap(session.auxiliarySessions(in: child))
        let source = UUID()
        let preview = UUID()
        XCTAssertTrue(previews.register(preview, kind: .quickView(source: source)))
        XCTAssertTrue(session.hasQuickView(for: source))
        previews.suspendQuickView(preview)
        XCTAssertTrue(session.hasQuickView(for: source))
        session.closeWindow(child)
        XCTAssertFalse(session.hasQuickView(for: source))
    }

    func testLocalizedMatchUsesTitlesAndFullAddress() throws {
        let profile = UUID()
        let url = try XCTUnwrap(URL(string: "https://example.test/news?q=project"))
        let tab = AvenTab(url: url, title: "Café · Тест · ქართული")
        let entry = ArchivedTab(tab: tab, spaceID: UUID(), profileID: profile)
        for query in ["Cafe\u{301}", "CAFE", "ТЕСТ", "ქართული", "Q=PROJECT", "missing"] {
            let expected =
                tab.title.localizedCaseInsensitiveContains(query)
                || url.absoluteString.localizedCaseInsensitiveContains(query)
            let matches = CommandBarResult.closedTabs(matching: query, in: [entry], profileID: profile)
            XCTAssertEqual(matches, expected ? [tab] : [], query)
        }
    }

    func testStopsReadingAfterFifthAvailableDestination() throws {
        let entries = try (0..<100).map { index in
            AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/\(index)")))
        }
        var visited = 0
        let candidates = entries.lazy.map { tab in
            visited += 1
            return tab
        }
        let results = CommandBarResult.matches(
            tabs: [], history: [], closedTabs: candidates, suggestions: [], excluding: [entries[0].url])
        XCTAssertEqual(visited, 6)
        XCTAssertEqual(results, entries[1...5].map(CommandBarResult.closed))
    }
}
