import AvenCore
import Foundation
import XCTest

final class CommandRankingTests: XCTestCase {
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
