import AvenCore
import Foundation
import XCTest

final class CommandRankingTests: XCTestCase {
    func testLocalFolioInsertionPreservesPagesAndSkipsPlaceholder() throws {
        let id = UUID()
        var drawing = AvenTab(url: try XCTUnwrap(URL(string: "about:blank")))
        drawing.folioID = id
        let page = AvenTab(url: try XCTUnwrap(URL(string: "https://notes.test/")))
        let rows: [CommandCatalogRow] = [
            .destination(.navigation), .destination(.tab(drawing)), .destination(.tab(page)), .browse(""),
        ]
        let title = "Field notes"
        let normal = CommandCatalogRow.insertingFolios([(id, title)], in: rows, first: false)
        XCTAssertEqual(normal, [.destination(.navigation), .destination(.tab(page)), .folio(id, title), .browse("")])
        let priority = CommandCatalogRow.insertingFolios([(id, title)], in: rows, first: true)
        XCTAssertEqual(priority, [.folio(id, title), .destination(.navigation), .destination(.tab(page)), .browse("")])
        var session = CommandBarSession()
        session.previewSelection(in: priority)
        XCTAssertNil(session.completion(in: priority, tab: false, input: nil))
    }

    func testAutomaticAndClientResolvedInputsGiveIdenticalResults() throws {
        let mail = AvenTab(url: try XCTUnwrap(URL(string: "https://app.fastmail.com/inbox")), title: "Inbox")
        let weak = AvenTab(url: try XCTUnwrap(URL(string: "https://other.test/fastmail")), title: "About Fastmail")
        let provider = try XCTUnwrap(SearchProvider(name: "Fastmail", queryURL: "https://search.test/?q={query}"))
        let cases: [(String, [CommandBarResult])] = [
            ("fastmail", [.tab(mail), .tab(weak), .provider(provider), .navigation]),
            ("fastmail pricing", [.navigation, .tab(weak), .tab(mail), .provider(provider)]),
            ("fastmail.com", [.navigation, .tab(weak), .tab(mail), .provider(provider)]),
            ("", [.tab(weak), .tab(mail)]),
        ]
        // Supply the same candidates for every case to isolate ordering from client filtering.
        for (query, expected) in cases {
            var session = CommandBarSession()
            session.query = query
            let input = NavigationInput.resolve(query, applicationForURL: { _ in nil })
            let automatic = session.results(
                tabs: [weak, mail], providers: [provider], closed: [], excluding: [], suggestions: nil)
            let resolved = session.results(
                tabs: [weak, mail], providers: [provider], closed: [], excluding: [], suggestions: nil,
                ordering: .adaptive(input))
            XCTAssertEqual(automatic, expected, query)
            XCTAssertEqual(resolved, expected, query)
        }
    }

    func testRejectedDestinationAndPreviousSearchCannotStealReturn() throws {
        var session = CommandBarSession()
        session.query = "fastmail"
        let lastSearch = AvenTab(
            url: try XCTUnwrap(URL(string: "https://search.test/?q=fastmail")), title: "Fastmail results")
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://app.fastmail.com")))
        XCTAssertEqual(
            session.results(tabs: [lastSearch], providers: [], closed: [], excluding: [], suggestions: nil),
            [.navigation, .tab(lastSearch)])
        XCTAssertEqual(
            session.results(
                tabs: [tab], providers: [], closed: [], excluding: [], suggestions: nil, ordering: .adaptive(nil)),
            [.navigation, .tab(tab)])
    }

    func testDirectInputExcludesDuplicateHistoryWithoutClientFiltering() throws {
        var session = CommandBarSession()
        session.query = "fastmail.com"
        let lookup = session.lookup(profileID: UUID(), addingSplit: false)
        let request = try XCTUnwrap(session.beginHistory(for: lookup))
        let duplicate = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://fastmail.com/", "visited": 1.0]))
        session.finishHistory([duplicate], request: request, current: lookup)
        XCTAssertEqual(
            session.results(tabs: [], providers: [], closed: [], excluding: [], suggestions: nil, history: lookup),
            [.navigation])
    }

    func testRefreshRetainsSuggestionAndRejectsReplacementProvider() throws {
        var workflow = CommandBarSession()
        let result = CommandCatalogRow.destination(.suggestion("coffee beans"))
        let direct = CommandCatalogRow.destination(.navigation)
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://coffee.test")))
        workflow.selectedIndex = 1
        workflow.retainSelection(from: [direct, result], in: [direct, .destination(.closed(tab)), result])
        XCTAssertEqual(workflow.selectedIndex, 2)
        workflow.retainSelection(from: [direct, .destination(.closed(tab)), result], in: [direct])
        XCTAssertEqual(workflow.selectedIndex, 0)
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/%s"))
        let other = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://other.test/%s"))
        _ = workflow.submit(.provider(provider), canNavigate: true, addingSplit: false)
        workflow.query = "host.test"
        XCTAssertFalse(workflow.retireMissingProvider(in: [provider]))
        XCTAssertTrue(workflow.retireMissingProvider(in: [other]))
        XCTAssertNil(workflow.provider)
        XCTAssertEqual(workflow.query, "host.test")
    }

    func testTabCompletionOnlyScopesSearchOrAnExplicitProvider() throws {
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/?q={query}"))
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://docs.test")))
        let rows: [CommandBarResult] = [.navigation, .tab(tab), .provider(provider)]
        let input = NavigationInput.resolve("docs", applicationForURL: { _ in nil })
        XCTAssertEqual(rows[0].providerForTab(in: rows, input: input), provider)
        XCTAssertNil(rows[0].providerForTab(in: rows, input: .page(tab.url)))
        XCTAssertNil(rows[1].providerForTab(in: rows, input: input))
        XCTAssertEqual(rows[2].providerForTab(in: rows, input: nil), provider)
    }
}
