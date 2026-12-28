import Foundation
import XCTest
@testable import AvenCore

final class CommandBarCompletionTests: XCTestCase {
    func testPreviewLeavesLookupAndReturnIntactUntilAccepted() throws {
        var session = CommandBarSession()
        session.query = "docs"
        let profile = UUID()
        let lookup = session.lookup(profileID: profile, addingSplit: true)
        let address = "https://example.test:8443/a%20path?q=one%20two#part"
        let tab = AvenTab(url: try XCTUnwrap(URL(string: address)), title: "Docs")
        let history = try XCTUnwrap(HistoryMatch(snapshot: ["url": address, "visited": 1234.0]))
        let rows: [CommandCatalogRow] = [
            .destination(.tab(tab)), .destination(.navigation), .destination(.history(history)),
            .destination(.closed(tab)), .destination(.suggestion("docs near me")),
        ]
        XCTAssertNil(session.previewText(in: rows))
        XCTAssertEqual(session.completion(in: rows, tab: false, input: nil), .fill(address))
        for (index, text) in [address, nil, address, address, "docs near me"].enumerated() {
            session.selectedIndex = index
            session.previewSelection(in: rows)
            XCTAssertEqual(session.previewText(in: rows), text)
            for tabKey in [true, false] {
                XCTAssertEqual(
                    session.completion(in: rows, tab: tabKey, input: nil), text.map(CommandBarSession.Completion.fill))
            }
            XCTAssertEqual(session.lookup(profileID: profile, addingSplit: true), lookup)
        }
        session.selectedIndex = 0
        session.previewSelection(in: rows)
        guard case .selectTab(tab.id, true) = session.submit(.tab(tab), canNavigate: true, addingSplit: true)
        else { return XCTFail("Preview must preserve Switch to Tab") }
        session.query = address
        session.queryChanged()
        XCTAssertNil(session.previewText(in: rows))
        XCTAssertEqual(session.selectedIndex, 0)
        XCTAssertEqual(
            session.results(tabs: [tab], providers: [], closed: [], excluding: [], suggestions: nil).first, .navigation)
        guard case .navigate(address, true) = session.submit(.navigation, canNavigate: true, addingSplit: true)
        else { return XCTFail("Accepted text should use ordinary navigation") }
    }

    func testProviderPriorityAndRowsWithoutCompletions() throws {
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://example.test/?q={query}"))
        var session = CommandBarSession()
        session.query = "doc"
        let input = NavigationInput.resolve(session.query, applicationForURL: { _ in nil })
        let rows: [CommandCatalogRow] = [
            .destination(.navigation), .destination(.provider(provider)), .destination(.suggestion("docs")),
            .action(CommandAction(.siteSettings, "Site settings")), .browse("doc"), .folio(UUID(), "Document"),
            .destination(.suggestion("two\nlines")),
        ]
        for index in rows.indices {
            session.selectedIndex = index
            session.previewSelection(in: rows)
            let text = index == 2 ? "docs" : nil
            XCTAssertEqual(session.previewText(in: rows), text)
            let fill = text.map(CommandBarSession.Completion.fill)
            XCTAssertEqual(session.completion(in: rows, tab: false, input: input), fill)
            XCTAssertEqual(
                session.completion(in: rows, tab: true, input: input), index < 2 ? .provider(provider) : fill)
        }
        XCTAssertNil(session.completion(in: [], tab: true, input: input))
    }

    func testLateRowsPreserveThePreviewAndRemovalRestoresTheDraft() throws {
        var session = CommandBarSession()
        session.query = "cat"
        var rows: [CommandCatalogRow] = [.destination(.navigation), .destination(.suggestion("cat food"))]
        session.moveSelection(by: 1, rowCount: rows.count)
        session.previewSelection(in: rows)
        let entry = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://cat.test/", "visited": 1234.0]))
        rows.insert(.destination(.history(entry)), at: 1)
        XCTAssertTrue(session.reconcileSelection(in: rows))
        XCTAssertEqual(session.selectedIndex, 2)
        XCTAssertEqual(session.previewText(in: rows), "cat food")
        rows[2] = .destination(.suggestion("cat toys"))
        XCTAssertNil(session.previewText(in: rows))
        XCTAssertFalse(session.reconcileSelection(in: rows))
        XCTAssertEqual(session.selectedIndex, 0)
        XCTAssertEqual(session.query, "cat")
        XCTAssertNil(session.previewText(in: rows))
    }

    func testLiveTabMetadataPreservesSelectionButNewAddressInvalidatesIt() throws {
        var session = CommandBarSession()
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/path")))
        var rows: [CommandCatalogRow] = [.destination(.navigation), .destination(.tab(tab))]
        session.selectedIndex = 1
        session.previewSelection(in: rows)
        tab.title = "Page loaded"
        tab.faviconData = Data([1, 2, 3])
        rows[1] = .destination(.tab(tab))
        XCTAssertTrue(session.reconcileSelection(in: rows))
        XCTAssertEqual(session.selectedIndex, 1)
        XCTAssertEqual(session.previewText(in: rows), tab.url.absoluteString)
        tab.url = try XCTUnwrap(URL(string: "https://example.test/other"))
        rows[1] = .destination(.tab(tab))
        XCTAssertNil(session.previewText(in: rows))
        XCTAssertFalse(session.reconcileSelection(in: rows))
        XCTAssertEqual(session.selectedIndex, 0)
    }

    func testCompletionOmitsCredentialsAndLocalFolioPlaceholders() throws {
        var session = CommandBarSession()
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://user:secret@example.test/path?q=test#part")))
        let rows: [CommandCatalogRow] = [.destination(.tab(tab))]
        session.previewSelection(in: rows)
        XCTAssertEqual(session.previewText(in: rows), "https://example.test/path?q=test#part")
        session.resetSelection()
        tab.folioID = UUID()
        XCTAssertNil(session.completion(in: [.destination(.tab(tab))], tab: false, input: nil))
    }
}
