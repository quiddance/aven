import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopHistoryPresentationTests: XCTestCase {
    private typealias History = DesktopHistoryPresentation
    private let workspace = Workspace()
    private let window = UUID()
    private let generation = UUID()
    private let historyRevision = UUID()
    private var scope: History.Scope {
        .init(window: window, profile: workspace.profiles[0].id, generation: generation)
    }

    private func lookup(query: String = "Hidden query", offset: Int = 0) -> History.Lookup {
        .init(scope: scope, query: query, offset: offset, historyRevision: historyRevision)
    }

    private func visit(
        _ title: String = "News", address: String = "https://example.test/", time: Double = 1, visited: String = "Today"
    ) throws -> History.Visit {
        let match = try XCTUnwrap(HistoryMatch(snapshot: ["url": address, "title": title, "visited": time]))
        return .init(match: match, visited: visited)
    }

    private func source(_ rows: [History.Visit], offset: Int = 0) -> History.Source {
        let current = lookup(offset: offset)
        return .init(
            lookup: current, workspace: workspace, isPrivate: false, available: true, earlier: true,
            page: .ready(current, rows))
    }

    private func frame(_ pane: History, _ source: History.Source) throws -> NSDictionary {
        let data = try XCTUnwrap(pane.present(current: source, admitted: true))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    private func action(_ pane: History, _ suffix: String) -> Data {
        Data("1|\(pane.session.uuidString)|\(pane.revision)|\(suffix)".utf8)
    }

    func testOnlyDisplayFieldsAndSingleUseRequests() throws {
        let pane = History(scope: scope)
        let item = try visit("")
        let current = source([item])
        XCTAssertEqual(
            try frame(pane, current),
            [
                "version": 1, "session": pane.session.uuidString, "revision": 1,
                "profile": workspace.profiles[0].name, "state": "ready",
                "rows": [["title": "example.test", "address": item.match.url.absoluteString, "visited": item.visited]],
                "earlier": true, "clear": true, "newer": false, "older": false,
            ])
        let expected: [(String, History.Effect)] = [
            ("open|0", .open(scope.profile, item.match.url)), ("clear", .confirmClear(scope.profile)),
            ("earlier", .earlier(scope.profile)), ("done", .done),
        ]
        for (suffix, effect) in expected {
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            let request = action(pane, suffix)
            XCTAssertEqual(pane.resolve(request, current: current, admitted: true), effect)
            XCTAssertNil(pane.resolve(request, current: current, admitted: true))
        }
        for suffix in [
            "open|00", "open|+0", "open|-0", "open|1", "open|0|1", "open|\(item.match.url)",
            "open|9999999999999999999999999", "clear|1", "done\n", "newer", "older", String(repeating: "x", count: 97),
        ] {
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            XCTAssertNil(pane.resolve(action(pane, suffix), current: current, admitted: true))
            XCTAssertFalse(pane.isCurrent(current: current, admitted: true))
        }
    }

    func testPagingUsesOneHiddenLookaheadAndChecksTheWholePage() throws {
        let pane = History(scope: scope)
        let rows = try (0...100).map { try visit("Visit \($0)", address: "https://example.test/\($0)") }
        let current = source(rows, offset: 100)
        let page = try frame(pane, current)
        XCTAssertEqual((page["rows"] as? NSArray)?.count, 100)
        XCTAssertEqual(page["older"] as? Bool, true)
        XCTAssertEqual(page["newer"] as? Bool, true)
        XCTAssertNil(pane.resolve(action(pane, "open|100"), current: current, admitted: true))
        let actions: [(String, History.Effect)] = [
            ("newer", .page(0)), ("older", .page(200)),
            ("open|99", .open(scope.profile, rows[99].match.url)),
        ]
        for (suffix, effect) in actions {
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            XCTAssertEqual(pane.resolve(action(pane, suffix), current: current, admitted: true), effect)
        }
        var changed = rows
        changed[100] = try visit("Different")
        XCTAssertNotNil(pane.present(current: current, admitted: true))
        XCTAssertNil(pane.resolve(action(pane, "older"), current: source(changed, offset: 100), admitted: true))
        XCTAssertEqual(try frame(pane, source(Array(rows.dropLast())))["older"] as? Bool, false)
        XCTAssertNil(pane.present(current: source(rows + [rows[0]]), admitted: true))
        for offset in [-100, 1, 99, 101] {
            XCTAssertNil(pane.present(current: source([], offset: offset), admitted: true))
        }
        let last = Int.max - Int.max % 100
        XCTAssertEqual(try frame(pane, source(rows, offset: last))["older"] as? Bool, false)
    }

    func testLoadingFailureEmptyAndStaleResults() throws {
        let pane = History(scope: scope)
        var current = source([], offset: 100)
        current.earlier = false
        let stale = lookup()
        let pages: [(History.Page, String)] = [
            (.loading, "loading"), (.ready(stale, [try visit()]), "loading"), (.failed(stale), "loading"),
            (.failed(current.lookup), "failed"), (.ready(current.lookup, []), "ready"),
        ]
        for (page, state) in pages {
            current.page = page
            let data = try frame(pane, current)
            XCTAssertEqual(data["state"] as? String, state)
            XCTAssertEqual(data["rows"] as? NSArray, [])
            XCTAssertEqual(data["clear"] as? Bool, true)
            XCTAssertEqual(data["newer"] as? Bool, true)
            XCTAssertEqual(data["earlier"] as? Bool, false)
            XCTAssertEqual(data["older"] as? Bool, false)
            XCTAssertNil(pane.resolve(action(pane, "earlier"), current: current, admitted: true))
        }
    }

    func testUnavailableNeverRevealsOrArmsHistory() throws {
        let pane = History(scope: scope)
        let current = source([try visit()])
        var restricted = current
        restricted.workspace.spaces[0].protection = .init(method: .password)
        var privateWindow = current
        privateWindow.isPrivate = true
        var missing = current
        missing.workspace.profiles = []
        var denied = current
        denied.available = false
        for hidden in [restricted, privateWindow, missing, denied] {
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            XCTAssertFalse(pane.isCurrent(current: hidden, admitted: true))
            XCTAssertNil(pane.resolve(action(pane, "open|0"), current: current, admitted: true))
            let data = try frame(pane, hidden)
            XCTAssertEqual(
                data,
                [
                    "version": 1, "session": pane.session.uuidString, "revision": pane.revision,
                    "profile": "", "state": "unavailable", "rows": [],
                    "earlier": false, "clear": false, "newer": false, "older": false,
                ])
            for suffix in ["open|0", "earlier", "clear", "newer", "older"] {
                XCTAssertNotNil(pane.present(current: hidden, admitted: true))
                XCTAssertNil(pane.resolve(action(pane, suffix), current: hidden, admitted: true))
            }
            XCTAssertNotNil(pane.present(current: hidden, admitted: true))
            XCTAssertEqual(pane.resolve(action(pane, "done"), current: hidden, admitted: true), .done)
        }
        XCTAssertNil(pane.present(current: current, admitted: false))
    }

    func testSelectedTabProfileAndProtectedAssignment() throws {
        var current = source([try visit()])
        let other = AvenProfile(name: "Other")
        current.workspace.profiles.append(other)
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test")))
        tab.profileID = other.id
        current.workspace.spaces[0].tabs = [tab]
        current.workspace.spaces[0].selectedTabID = tab.id
        let otherScope = History.Scope(window: window, profile: other.id, generation: UUID())
        let pane = History(scope: otherScope)
        current.lookup = .init(scope: otherScope, query: "", offset: 0, historyRevision: historyRevision)
        current.page = .ready(current.lookup, [try visit()])
        XCTAssertEqual(try frame(pane, current)["profile"] as? String, other.name)
        var locked = AvenSpace(name: "Locked", profileID: other.id)
        locked.protection = .init(method: .password)
        current.workspace.spaces.append(locked)
        XCTAssertNil(pane.resolve(action(pane, "clear"), current: current, admitted: true))
        XCTAssertEqual(try frame(pane, current)["state"] as? String, "unavailable")
    }
}

extension DesktopHistoryPresentationTests {
    func testScopeQueryRevisionAndTargetMustRemainCurrent() throws {
        let pane = History(scope: scope)
        let item = try visit("Café")
        let current = source([item])
        for other in [
            History.Scope(window: UUID(), profile: scope.profile, generation: generation),
            History.Scope(window: window, profile: UUID(), generation: generation),
            History.Scope(window: window, profile: scope.profile, generation: UUID()),
        ] {
            var foreign = current
            foreign.lookup = .init(
                scope: other, query: current.lookup.query, offset: 0, historyRevision: historyRevision)
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            XCTAssertNil(pane.resolve(action(pane, "open|0"), current: foreign, admitted: true))
            XCTAssertNil(pane.present(current: foreign, admitted: true))
        }
        var changed = current
        changed.lookup = .init(scope: scope, query: current.lookup.query, offset: 0, historyRevision: UUID())
        changed.page = .ready(changed.lookup, [item])
        var renamed = current
        renamed.workspace.profiles[0].name = "Changed"
        var engine = current
        engine.earlier = false
        for replacement in [
            renamed, engine, changed, source([item], offset: 100),
            source([try visit("Cafe\u{301}")]), source([try visit("Café", time: 2)]),
            source([try visit("Café", visited: "Yesterday")]),
            source([try visit("Café", address: "https://other.test/")]),
        ] {
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            XCTAssertNil(pane.resolve(action(pane, "open|0"), current: replacement, admitted: true))
        }
        var exact = current
        exact.lookup = lookup(query: "café")
        exact.page = .ready(exact.lookup, [item])
        XCTAssertNotNil(pane.present(current: exact, admitted: true))
        exact.lookup = lookup(query: "cafe\u{301}")
        XCTAssertNil(pane.resolve(action(pane, "open|0"), current: exact, admitted: true))
        XCTAssertEqual(try frame(pane, exact)["state"] as? String, "loading")
    }

    func testStaleEnvelopesAndRetirement() throws {
        let pane = History(scope: scope)
        let current = source([])
        XCTAssertNotNil(pane.present(current: current, admitted: true))
        let stale = action(pane, "clear")
        XCTAssertNotNil(pane.present(current: current, admitted: true))
        let second = History(scope: scope)
        XCTAssertNotNil(second.present(current: current, admitted: true))
        XCTAssertNotNil(second.present(current: current, admitted: true))
        for data in [stale, action(second, "clear"), Data("1|\(pane.session)|02|clear".utf8)] {
            XCTAssertNil(pane.resolve(data, current: current, admitted: true))
            XCTAssertTrue(pane.isCurrent(current: current, admitted: true))
        }
        XCTAssertNil(pane.resolve(action(pane, "clear"), current: current, admitted: false))
        XCTAssertNil(pane.resolve(action(pane, "clear"), current: current, admitted: true))
        XCTAssertNotNil(pane.present(current: current, admitted: true))
        pane.retire()
        XCTAssertNil(pane.resolve(action(pane, "done"), current: current, admitted: true))
    }

    func testLabelAndEncodedFrameLimits() throws {
        let pane = History(scope: scope)
        var current = source([])
        for invalid in [" ", "bad\nname", String(repeating: "é", count: 128)] {
            current.workspace.profiles[0].name = invalid
            XCTAssertNil(pane.present(current: current, admitted: true))
            XCTAssertNil(pane.present(current: source([try visit(visited: invalid)]), admitted: true))
        }
        for title in ["  ", "bad\0title", String(repeating: "界", count: 1366)] {
            XCTAssertNil(pane.present(current: source([try visit(title)]), admitted: true))
        }
        current = source([])
        current.lookup = lookup(query: String(repeating: "é", count: 4097))
        XCTAssertNil(pane.present(current: current, admitted: true))
        let base = "https://example.test/"
        let address = base + String(repeating: "/", count: 16_384 - base.utf8.count)
        let row = try visit(
            String(repeating: "é", count: 2048), address: address, visited: String(repeating: "v", count: 255))
        XCTAssertNotNil(pane.present(current: source([row]), admitted: true))
        let oversized = source(Array(repeating: row, count: 100))
        XCTAssertNil(pane.present(current: oversized, admitted: true))
        XCTAssertFalse(pane.isCurrent(current: oversized, admitted: true))
    }
}

extension DesktopHistoryPresentationTests {
    func testSheetRequiresAnUnchangedProfileHistoryAddress() throws {
        let pane = History(scope: scope)
        let address = "https://example.test/results?q=red%20fox&lang=en"
        let item = try visit(address: address)
        let current = source([item])
        let page = try frame(pane, current)
        XCTAssertEqual((page["rows"] as? [[String: String]])?.first?["address"], address)
        XCTAssertEqual(
            pane.resolve(action(pane, "open|0"), current: current, admitted: true),
            .open(scope.profile, item.match.url))

        for invalid in [
            "file:///synthetic/document.txt", address + "#section", address + "&token=test",
            address + "&%61pi-key=test", address + "&custom_token=test", address + "&Custom-Signature=test",
        ] {
            let changed = try visit(address: invalid)
            let unsafe = source([changed])
            XCTAssertNotNil(pane.present(current: current, admitted: true))
            XCTAssertNil(pane.resolve(action(pane, "open|0"), current: unsafe, admitted: true))
            XCTAssertNil(pane.present(current: unsafe, admitted: true))
            XCTAssertNil(pane.present(current: source(Array(repeating: item, count: 100) + [changed]), admitted: true))
        }
    }

    func testStoreDestinationKeepsPublicFieldsAndSignalsTitleSuppression() throws {
        let safe = try XCTUnwrap(URL(string: "https://example.test/?q=red%20fox&lang=en"))
        let clean = try XCTUnwrap(HistoryMatch.profileDestination(for: safe))
        XCTAssertEqual(clean.url, safe)
        XCTAssertFalse(clean.hasSensitiveFields)
        for address in [
            safe.absoluteString + "#section", safe.absoluteString + "&access_token=test",
            "https://example.test/?q=red%20fox&%63ode=test&lang=en#fragment",
        ] {
            let url = try XCTUnwrap(URL(string: address))
            let filtered = try XCTUnwrap(HistoryMatch.profileDestination(for: url))
            XCTAssertEqual(filtered.url, safe)
            XCTAssertTrue(filtered.hasSensitiveFields)
            #if canImport(SQLite3) && canImport(ObjectiveC)
                XCTAssertEqual(ProfileHistory.historyAddress(url), filtered.url)
            #endif
        }
        for address in ["file:///synthetic/document.txt", "https://user:pass@example.test/"] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertNil(HistoryMatch.profileDestination(for: url))
            #if canImport(SQLite3) && canImport(ObjectiveC)
                XCTAssertNil(ProfileHistory.historyAddress(url))
            #endif
        }
    }
}

extension DesktopHistoryPresentationTests {
    private func startSearch(_ pane: History, visits: [History.Visit] = []) throws -> History.Source {
        var current = source(visits)
        current.lookup = try XCTUnwrap(pane.lookup(historyRevision: historyRevision))
        current.page = .ready(current.lookup, visits)
        XCTAssertEqual(current.lookup.query, "")
        XCTAssertEqual(current.lookup.offset, 0)
        XCTAssertEqual(try frame(pane, current)["generation"] as? Int, 0)
        return current
    }

    private func edit(
        _ pane: History, _ current: History.Source, _ generation: UInt64, _ text: String,
        session: UUID? = nil, live: History.Live? = nil, admitted: Bool = true
    ) -> History.Lookup? {
        pane.commit(
            .init(session: session ?? pane.session, generation: generation, text: text),
            live: live
                ?? .init(session: pane.session, generation: generation, text: text, focused: true, marked: false),
            current: current, admitted: admitted)
    }

    func testHistorySearchRejectsLatePagesAcrossRepeatedQueries() throws {
        let pane = History(scope: scope, search: true)
        let item = try visit()
        var current = try startSearch(pane, visits: [item])
        let initial = current.lookup
        let stale = action(pane, "open|0")
        let text = "  Café  "
        let first = try XCTUnwrap(edit(pane, current, 1, text))
        XCTAssertEqual(first.query, text)
        current.lookup = first
        XCTAssertNil(pane.resolve(stale, current: current, admitted: true))
        current.lookup = try XCTUnwrap(edit(pane, current, 2, "second"))
        current.lookup = try XCTUnwrap(edit(pane, current, 3, text))
        XCTAssertNotEqual(current.lookup, first)
        XCTAssertNil(edit(pane, current, 2, "late"))
        XCTAssertEqual(pane.lookup(historyRevision: historyRevision), current.lookup)
        current.page = .ready(first, [item])
        let loading = try frame(pane, current)
        XCTAssertEqual(loading["generation"] as? Int, 3)
        XCTAssertEqual(loading["state"] as? String, "loading")
        XCTAssertEqual(loading["rows"] as? NSArray, [])
        XCTAssertNil(pane.resolve(action(pane, "open|0"), current: current, admitted: true))
        current.page = .ready(current.lookup, [item])
        let data = try XCTUnwrap(pane.present(current: current, admitted: true))
        XCTAssertNil(data.range(of: Data(text.utf8)))
        XCTAssertEqual(
            pane.resolve(action(pane, "open|0"), current: current, admitted: true), .open(scope.profile, item.match.url)
        )
        current.lookup = try XCTUnwrap(edit(pane, current, 4, ""))
        current.page = .failed(initial)
        XCTAssertEqual(try frame(pane, current)["state"] as? String, "loading")
    }

    func testHistorySearchOwnsPagingAndResetsOnStoreRevision() throws {
        let pane = History(scope: scope, search: true)
        let visits = try (0...100).map { try visit(address: "https://example.test/\($0)") }
        var current = try startSearch(pane, visits: visits)
        XCTAssertEqual(pane.resolve(action(pane, "older"), current: current, admitted: true), .page(100))
        current.lookup = try XCTUnwrap(pane.lookup(historyRevision: historyRevision))
        XCTAssertEqual(current.lookup.offset, 100)
        current.lookup = try XCTUnwrap(edit(pane, current, 1, "query"))
        XCTAssertEqual(current.lookup.offset, 0)
        let first = current.lookup
        current.page = .ready(first, visits)
        XCTAssertNotNil(pane.present(current: current, admitted: true))
        XCTAssertEqual(pane.resolve(action(pane, "older"), current: current, admitted: true), .page(100))
        current.lookup = try XCTUnwrap(pane.lookup(historyRevision: historyRevision))
        XCTAssertEqual(try frame(pane, current)["newer"] as? Bool, true)
        let stale = action(pane, "newer")
        current.lookup = try XCTUnwrap(pane.lookup(historyRevision: UUID()))
        XCTAssertEqual(current.lookup.query, "query")
        XCTAssertEqual(current.lookup.offset, 0)
        XCTAssertNil(pane.resolve(stale, current: current, admitted: true))
        current.lookup = try XCTUnwrap(pane.lookup(historyRevision: historyRevision))
        XCTAssertNotEqual(first, current.lookup)
        let loading = try frame(pane, current)
        XCTAssertEqual(loading["state"] as? String, "loading")
        XCTAssertEqual(loading["generation"] as? Int, 1)
        XCTAssertEqual(loading["newer"] as? Bool, false)
    }

    func testHistorySearchRequiresFreshFocusedCommittedText() throws {
        let cases: [(String, String, Bool, Bool, UInt64)] = [
            ("txt", "txt", false, false, 1), ("txt", "txt", true, true, 1),
            ("café", "cafe\u{301}", true, false, 1), ("txt", "txt", true, false, 2),
            ("", "", true, false, 1), ("a\nb", "a\nb", true, false, 1),
            ("a\0b", "a\0b", true, false, 1),
            (String(repeating: "a", count: 8193), String(repeating: "a", count: 8193), true, false, 1),
        ]
        for (text, committed, focused, marked, generation) in cases {
            let pane = History(scope: scope, search: true)
            let current = try startSearch(pane)
            let live = History.Live(
                session: pane.session, generation: generation, text: committed, focused: focused, marked: marked)
            XCTAssertNil(edit(pane, current, 1, text, live: live))
            XCTAssertNil(pane.lookup(historyRevision: historyRevision))
            XCTAssertFalse(pane.isCurrent(current: current, admitted: true))
        }
        let pane = History(scope: scope, search: true)
        let current = try startSearch(pane)
        XCTAssertNil(edit(pane, current, 1, "other", session: UUID()))
        XCTAssertTrue(pane.isCurrent(current: current, admitted: true))
        XCTAssertNil(edit(pane, current, 2, "skipped"))
        XCTAssertNil(pane.lookup(historyRevision: historyRevision))
        let replacement = History(scope: scope, search: true)
        let fresh = try startSearch(replacement)
        XCTAssertNil(edit(replacement, current, 1, "foreign lookup"))
        XCTAssertNotNil(edit(replacement, fresh, 1, String(repeating: "é", count: 4096)))
        replacement.retire()
        XCTAssertNil(replacement.lookup(historyRevision: historyRevision))
        let legacy = History(scope: scope)
        XCTAssertNil(legacy.lookup(historyRevision: historyRevision))
        XCTAssertNil(edit(legacy, source([]), 1, "not opted in"))
    }

    func testHistorySearchRefusalRetiresResultsForMalformedCurrentPage() throws {
        let item = try visit()
        let unsafe = try visit(address: "https://example.test/?token=fixture")
        for rows in [[unsafe], Array(repeating: item, count: 102)] {
            let pane = History(scope: scope, search: true)
            let current = try startSearch(pane, visits: [item])
            let open = action(pane, "open|0")
            var malformed = current
            malformed.page = .ready(current.lookup, rows)
            XCTAssertNil(edit(pane, malformed, 0, "stale"))
            XCTAssertNil(edit(pane, malformed, 1, "foreign", session: UUID()))
            XCTAssertTrue(pane.isCurrent(current: current, admitted: true))

            XCTAssertNil(edit(pane, malformed, 1, "current"))
            XCTAssertNil(pane.resolve(open, current: current, admitted: true))
            XCTAssertNil(pane.lookup(historyRevision: historyRevision))
            XCTAssertNil(pane.present(current: current, admitted: true))
            XCTAssertNil(edit(pane, current, 1, "retry"))
        }
    }

    func testHistorySearchCannotReviveAfterWithdrawal() throws {
        for reason in ["lock", "private", "gone", "storage", "denied"] {
            let pane = History(scope: scope, search: true)
            var current = try startSearch(pane)
            current.lookup = try XCTUnwrap(edit(pane, current, 1, "private draft"))
            var withdrawn = current
            switch reason {
            case "lock": withdrawn.workspace.spaces[0].protection = .init(method: .password)
            case "private": withdrawn.isPrivate = true
            case "gone": withdrawn.workspace.profiles = []
            case "storage": withdrawn.available = false
            default: break
            }
            // A delayed callback observes withdrawal even between accepted edits.
            XCTAssertNil(edit(pane, withdrawn, 1, "late", admitted: reason != "denied"))
            XCTAssertNil(pane.lookup(historyRevision: historyRevision))
            XCTAssertNil(edit(pane, current, 2, "next"))
            if reason == "denied" {
                XCTAssertNil(pane.present(current: current, admitted: true))
            } else {
                let unavailable = try frame(pane, current)
                XCTAssertEqual(unavailable["state"] as? String, "unavailable")
                XCTAssertEqual(unavailable["generation"] as? Int, 1)
                XCTAssertEqual(unavailable["profile"] as? String, "")
                XCTAssertEqual(pane.resolve(action(pane, "done"), current: current, admitted: true), .done)
                XCTAssertNil(pane.present(current: current, admitted: true))
            }
        }
    }
}
