import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandRowsTests: XCTestCase {
    private func fixture() throws -> (DesktopWorkspace, AvenSpace) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let first = AvenTab(url: try XCTUnwrap(URL(string: "https://first.test/")))
        let second = AvenTab(url: try XCTUnwrap(URL(string: "https://second.test/")))
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = first.id
        let profile = AvenProfile(name: "Other")
        workspace.profiles.append(profile)
        workspace.spaces.append(AvenSpace(name: "Work", profileID: profile.id))
        try JSONEncoder().encode(workspace).write(to: path)
        return (try DesktopWorkspace(path: path.path), workspace.spaces[0])
    }

    func testLateHistoryFollowsSelectedSuggestionAndRejectsReplacedRequests() throws {
        let (owner, space) = try fixture()
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        let base = try XCTUnwrap(URL(string: "https://search.test/"))
        let match = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://history.test/coffee", "visited": 1.0]))
        func project(_ complete: Bool) -> Bool {
            var urls = ["coffee": base]
            if complete { urls["coffee beans"] = base.appendingPathComponent("beans") }
            return bar.setNativeSearch(
                profile: space.profileID, query: "coffee", state: 1, suggestions: true, epoch: 1, urls: urls)
        }
        bar.setQuery("coffee")
        XCTAssertTrue(project(false))
        let stale = try XCTUnwrap(bar.beginHistory())
        let old = try XCTUnwrap(bar.beginSuggestions())
        bar.setQuery("other")
        bar.setQuery("coffee")
        XCTAssertTrue(project(false))
        let history = try XCTUnwrap(bar.beginHistory())
        let suggestions = try XCTUnwrap(bar.beginSuggestions())
        let data = Data(#"["coffee",["coffee beans"]]"#.utf8)
        XCTAssertTrue(
            bar.finishSuggestions(token: suggestions.token, profile: space.profileID, endpoint: base, data: data))
        XCTAssertTrue(project(true))
        let initial = try XCTUnwrap(bar.projectedRows()).list
        XCTAssertEqual(initial.map(\.id.target), [.navigation, .suggestion("coffee beans")])
        bar.moveSelection(1)
        let id = try XCTUnwrap(initial.last?.id)
        XCTAssertTrue(
            bar.finishHistory(token: history.token, profile: space.profileID, count: 1, counted: false) { _ in match })
        XCTAssertTrue(project(true))
        XCTAssertFalse(
            bar.finishHistory(token: stale.token, profile: space.profileID, count: 0, counted: false) { _ in nil })
        XCTAssertFalse(bar.finishSuggestions(token: old.token, profile: space.profileID, endpoint: base, data: data))
        let updated = try XCTUnwrap(bar.projectedRows()).list
        XCTAssertEqual(updated.map(\.id.target), [.navigation, .history(match.id), .suggestion("coffee beans")])
        XCTAssertEqual(updated.filter(\.selected).map(\.id), [id])
        _ = try XCTUnwrap(bar.beginSuggestions())
        let cleared = try XCTUnwrap(bar.projectedRows()).list
        XCTAssertFalse(cleared.contains { $0.id == id })
        XCTAssertEqual(cleared.filter(\.selected).map(\.id.target), [.navigation])
        bar.setQuery("other")
        XCTAssertEqual(bar.projectedRows()?.list.filter(\.selected).map(\.id.target), [.navigation])
        bar.setQuery("coffee")
        XCTAssertNotEqual(bar.projectedRows()?.list.first?.id, initial.first?.id)
    }

    func testRetiredChildCannotReadPrimaryResults() throws {
        let (owner, _) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, child: child.id, editCurrent: false))
        bar.setQuery("coffee")
        XCTAssertNotNil(bar.projectedRows())
        owner.closeRegularWindow(child.id)
        XCTAssertNil(bar.projectedRows())
    }

    func testFrequentRowsRemainOutsideSelection() throws {
        let (owner, space) = try fixture()
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        XCTAssertTrue(bar.enableNewDocument())
        let request = try XCTUnwrap(bar.beginHistory())
        let match = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://history.test/", "visited": 1.0]))
        XCTAssertTrue(
            bar.finishHistory(token: request.token, profile: space.profileID, count: 1, counted: true) { _ in match })
        let rows = try XCTUnwrap(bar.projectedRows(includeFrequent: true))
        XCTAssertEqual(rows.frequent.map(\.id.target), [.frequent(match.id)])
        bar.moveSelection(100)
        let moved = try XCTUnwrap(bar.projectedRows(includeFrequent: true))
        XCTAssertEqual(moved.list.filter(\.selected).map(\.id.target), [.newDocument])
        XCTAssertTrue(moved.frequent.filter(\.selected).isEmpty)
        XCTAssertEqual(rows.frequent.map(\.id), moved.frequent.map(\.id))
    }

    func testContextChangeRetiresSplitAndProfile() throws {
        let (owner, space) = try fixture()
        let split = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: true))
        split.setQuery("second")
        XCTAssertTrue(try XCTUnwrap(split.projectedRows()).list.contains { $0.id.target == .openTab(space.tabs[1].id) })
        try owner.mutate { $0.spaces[0].selectedTabID = space.tabs[1].id }
        XCTAssertNil(split.projectedRows())
        try owner.mutate { $0.spaces[0].selectedTabID = space.tabs[0].id }
        XCTAssertNil(split.projectedRows())
        let regular = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        let request = try XCTUnwrap(regular.beginHistory())
        XCTAssertNotNil(regular.projectedRows())
        try owner.mutate { $0.selectedSpaceID = $0.spaces[1].id }
        XCTAssertNil(regular.projectedRows())
        try owner.mutate { $0.selectedSpaceID = space.id }
        XCTAssertNil(regular.projectedRows())
        XCTAssertFalse(
            regular.finishHistory(token: request.token, profile: space.profileID, count: 0, counted: false) { _ in nil }
        )
    }

    private struct LegacyRow: Equatable {
        let kind: Int32
        let id: String
        let title: String
        let detail: String
        let hint: String
        let selected: Bool
        let enabled: Bool
    }

    private final class Visitor {
        var rows: [LegacyRow] = []
    }

    func testCatalogMatchesLegacyVisitorAndScopesIDsBySession() throws {
        let (owner, _) = try fixture()
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        let other = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        for session in [bar, other] {
            XCTAssertTrue(session.configureCatalog(.all))
            session.setQuery(">")
        }
        let rows = try XCTUnwrap(bar.projectedRows()).list
        XCTAssertTrue(rows.contains { $0.id.target == .action(.command(.downloads)) && $0.enabled })
        XCTAssertTrue(rows.contains { !$0.enabled && !$0.detail.isEmpty })
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        let second = try XCTUnwrap(other.projectedRows()).list
        XCTAssertEqual(rows.map(\.id.target), second.map(\.id.target))
        XCTAssertTrue(Set(rows.map(\.id)).isDisjoint(with: second.map(\.id)))
        let captured = Visitor()
        defer { withExtendedLifetime(bar) {} }
        visitCommandBar(Unmanaged.passUnretained(bar).toOpaque(), Unmanaged.passUnretained(captured).toOpaque()) {
            context, kind, id, title, detail, hint, selected, enabled in
            guard let context else { return }
            let visitor = Unmanaged<Visitor>.fromOpaque(context).takeUnretainedValue()
            visitor.rows.append(
                LegacyRow(
                    kind: kind, id: String(cString: id), title: String(cString: title),
                    detail: String(cString: detail), hint: String(cString: hint),
                    selected: selected != 0, enabled: enabled != 0))
        }
        let expected = try rows.map { row in
            guard case .action(let target) = row.id.target else { throw WorkspaceStatus.invalid }
            return LegacyRow(
                kind: 6, id: try XCTUnwrap(DesktopCommandCatalog.identifier(target)),
                title: row.title, detail: row.detail, hint: row.hint, selected: row.selected, enabled: row.enabled)
        }
        XCTAssertEqual(captured.rows, expected)
    }
}
