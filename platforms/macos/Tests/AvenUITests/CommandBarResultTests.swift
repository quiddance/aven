import Foundation
import XCTest

import AvenKit
@testable import AvenUI

final class CommandBarResultTests: XCTestCase {
    func testHoverChangesReturnTargetWithoutRequestingScroll() {
        var session = CommandBarSession()
        var selection = CommandBarSelection(pointerAtSelection: .zero)
        let edge = CGPoint(x: 30, y: 200)
        selection.hover(&session, index: 8, pointer: edge)
        XCTAssertEqual(session.selectedIndex, 8)
        XCTAssertNil(selection.keyboardTarget)

        selection.move(&session, by: 1, rowCount: 20, pointer: edge)
        XCTAssertEqual(selection.keyboardTarget, 9)
        selection.hover(&session, index: 10, pointer: edge)
        XCTAssertEqual(session.selectedIndex, 9)

        selection.hover(&session, index: 10, pointer: CGPoint(x: 30, y: 201))
        XCTAssertEqual(session.selectedIndex, 10)
        XCTAssertNil(selection.keyboardTarget)
        selection.move(&session, by: -1, rowCount: 20, pointer: edge)
        XCTAssertEqual(selection.keyboardTarget, 9)
    }

    func testLateInsertionScrollsKeyboardSelectionAfterFirstScrollButLeavesHoverAlone() throws {
        var session = CommandBarSession()
        var selection = CommandBarSelection(pointerAtSelection: .zero)
        let search = CommandRow.destination(.navigation)
        let suggestion = CommandRow.destination(.suggestion("coffee beans"))
        let initial = [search, suggestion]
        let history = try XCTUnwrap(
            HistoryMatch(snapshot: ["url": "https://coffee.test/", "title": "Coffee", "visited": 1234.0]))
        let expanded = [search, CommandRow.destination(.history(history)), suggestion]
        selection.move(&session, by: 1, rowCount: initial.count, pointer: .zero)
        XCTAssertEqual(selection.keyboardTarget, 1)
        selection.keyboardTarget = nil
        selection.refresh(&session, from: initial, in: expanded)
        XCTAssertEqual(session.selectedIndex, 2)
        XCTAssertEqual(selection.keyboardTarget, 2)
        selection.keyboardTarget = nil
        selection.refresh(&session, from: expanded, in: expanded)
        XCTAssertNil(selection.keyboardTarget)
        selection.hover(&session, index: 1, pointer: CGPoint(x: 1, y: 1))
        selection.hover(&session, index: 2, pointer: CGPoint(x: 1, y: 2))
        selection.refresh(&session, from: expanded, in: initial)
        XCTAssertEqual(session.selectedIndex, 1)
        XCTAssertNil(selection.keyboardTarget)
    }

    @MainActor
    func testCommandBarWidthAdaptsAndKeepsWindowGutters() {
        XCTAssertEqual(CommandBar.width(for: 560), 528)
        XCTAssertEqual(CommandBar.width(for: 800), 600)
        XCTAssertEqual(CommandBar.width(for: 1_050), 672)
        XCTAssertEqual(CommandBar.width(for: 1_600), 740)
    }

    @MainActor
    func testCommandBarResultsFitTheirRowsAndStopAtTheWindowCap() {
        XCTAssertEqual(CommandBar.resultsHeight(for: 600, rowCount: 0), 59)
        XCTAssertEqual(CommandBar.resultsHeight(for: 600, rowCount: 1), 59)
        XCTAssertEqual(CommandBar.resultsHeight(for: 600, rowCount: 6), 289)
        XCTAssertEqual(CommandBar.resultsHeight(for: 600, rowCount: 20), 324)
        XCTAssertEqual(CommandBar.resultsHeight(for: 1_600, rowCount: 20), 384)
    }

    @MainActor
    func testSuggestionWarmupUsesOnlyTheSecureOrigin() throws {
        let endpoint = try XCTUnwrap(URL(string: "https://user:password@example.test:8443/path?q=private#fragment"))
        let request = try XCTUnwrap(CommandBar.suggestionWarmupRequest(for: endpoint))
        XCTAssertEqual(request.url?.absoluteString, "https://example.test:8443/")
        XCTAssertEqual(request.httpMethod, "HEAD")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.httpBody)
        let insecure = try XCTUnwrap(URL(string: "http://example.test/suggest"))
        XCTAssertNil(CommandBar.suggestionWarmupRequest(for: insecure))
    }

    func testDuplicateHistoryDestinationsYieldToOpenTabsAndSuppressMatchingSuggestions() throws {
        func visit(_ address: String, title: String = "History") throws -> HistoryMatch {
            try XCTUnwrap(HistoryMatch(snapshot: ["url": address, "title": title, "visited": 1234.0]))
        }
        let open = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        let openVisit = try visit("https://EXAMPLE.test:443?utm_source=feed")
        let video = try visit("https://example.test/watch?v=1&gclid=xyz", title: "First video")
        let repeatVisit = try visit("https://example.test/watch?v=1", title: "Repeat visit")
        let otherVideo = try visit("https://example.test/watch?v=2")
        let anchor = try visit("https://example.test/watch?v=2#comments")
        let excluded = try visit("https://example.test/excluded")
        let closedDuplicate = AvenTab(url: repeatVisit.url)
        let closed = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/closed")))
        let closedTracked = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/closed?fbclid=123")))

        XCTAssertEqual(
            CommandBarResult.matches(
                tabs: [open], history: [openVisit, video, video, repeatVisit, otherVideo, anchor, excluded],
                closedTabs: [closedDuplicate, closed, closedTracked],
                suggestions: ["https://example.test", repeatVisit.url.absoluteString, "video search"],
                excluding: [excluded.url]),
            [
                .tab(open), .history(video), .history(otherVideo), .history(anchor), .closed(closed),
                .suggestion("video search"),
            ])
    }

    @MainActor
    func testResultAddressesKeepTheDestinationVisibleWithoutSignInOrTrackingParameters() throws {
        let address = try XCTUnwrap(URL(string: "https://user:pass@example.test/docs?token=secret#session"))
        XCTAssertEqual(CommandBar.displayAddress(address), "https://example.test/docs")
        let settings = try XCTUnwrap(URL(string: "chrome://settings/search?search=private"))
        XCTAssertEqual(CommandBar.displayAddress(settings), "chrome://settings/search")
        let file = try XCTUnwrap(URL(string: "file:///tmp/notes.txt?token=secret"))
        XCTAssertEqual(CommandBar.displayAddress(file), "file:///tmp/notes.txt")
    }
}
