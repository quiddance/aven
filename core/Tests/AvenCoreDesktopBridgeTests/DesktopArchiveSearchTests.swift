import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopArchiveSearchTests: XCTestCase {
    private typealias Search = DesktopArchiveSearch

    private func fixture(_ profiles: DesktopLibraryArchive.Profiles = .selected) throws
        -> (DesktopWorkspace, Search, Search.Live, ArchivedTab)
    {
        var workspace = Workspace()
        let space = workspace.spaces[0]
        let peer = AvenProfile(name: "Other")
        workspace.profiles.append(peer)
        let url = try XCTUnwrap(URL(string: "https://archive.invalid/hidden-path"))
        let record = ArchivedTab(
            tab: AvenTab(url: url, title: "Café"), spaceID: space.id,
            profileID: profiles == .selected ? space.profileID : peer.id)
        workspace.archivedTabs = [record]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let scope = Search.Scope(
            window: owner.primaryWindowID, space: space.id, profile: space.profileID,
            isPrivate: false, presentation: UUID(), profiles: profiles)
        let live = Search.Live(
            scope: scope, editor: UUID(), generation: 0, text: "", focused: true, marked: false, restoring: false)
        return (owner, Search(owner: owner, scope: scope, editor: live.editor), live, record)
    }

    private func intent(_ frame: Search.Frame, _ record: ArchivedTab) -> Data {
        Data("1|\(frame.session.uuidString)|\(frame.revision)|\(record.id.uuidString)".utf8)
    }

    func testPersistentEditorReplacesResultsAndClearsWithoutRestoring() throws {
        for mode in [DesktopLibraryArchive.Profiles.selected, .allEligible] {
            let (owner, search, initial, record) = try fixture(mode)
            let revision = owner.revision
            let first = search.refresh(live: initial)
            XCTAssertEqual(first.opening, initial.scope.presentation)
            XCTAssertEqual(first.generation, 0)
            XCTAssertNotNil(first.body)
            var live = initial
            live.generation = 1
            live.text = "no match"
            let edit = Search.Action(editor: live.editor, generation: 1, text: live.text, clear: false)
            XCTAssertTrue(search.commit(edit, live: live))
            XCTAssertFalse(search.commit(edit, live: live))
            XCTAssertNil(search.resolve(intent(first, record), generation: 0, live: initial))
            let empty = search.refresh(live: live)
            XCTAssertNotEqual(first.session, empty.session)
            XCTAssertEqual(empty.revision, 1)
            let body = try XCTUnwrap(empty.body)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual((json["rows"] as? [Any])?.count, 0)
            live.focused = false
            let clear = Search.Action(editor: live.editor, generation: 2, text: "", clear: true)
            XCTAssertTrue(search.commit(clear, live: live))
            XCTAssertFalse(search.commit(clear, live: live))
            XCTAssertNil(search.resolve(intent(empty, record), generation: 1, live: live))
            live.generation = 2
            live.text = ""
            XCTAssertNil(search.resolve(intent(first, record), generation: 2, live: live))
            let cleared = search.refresh(live: live)
            XCTAssertNotEqual(empty.session, cleared.session)
            XCTAssertNotEqual(first.session, cleared.session)
            XCTAssertEqual(cleared.opening, first.opening)
            XCTAssertEqual(cleared.generation, 2)
            XCTAssertNil(search.resolve(intent(first, record), generation: 2, live: live))
            let next = search.refresh(live: live)
            XCTAssertEqual(next.session, cleared.session)
            XCTAssertEqual(next.revision, 2)
            XCTAssertNil(search.resolve(intent(first, record), generation: 0, live: live))
            let action = intent(next, record)
            XCTAssertEqual(
                search.resolve(action, generation: 2, live: live),
                .init(window: live.scope.window, profile: record.profileID, record: record.id))
            XCTAssertNil(search.resolve(action, generation: 2, live: live))
            XCTAssertEqual(owner.revision, revision)
        }
    }

    func testClearRequiresCurrentDraftAndAppliedEmptyEditor() throws {
        let (owner, _, initial, record) = try fixture()
        var live = initial
        live.generation = 1
        live.text = "Café"
        let edit = Search.Action(editor: live.editor, generation: 1, text: live.text, clear: false)
        let clear = Search.Action(editor: live.editor, generation: 2, text: "", clear: true)
        func opened() -> Search {
            let search = Search(owner: owner, scope: initial.scope, editor: live.editor)
            XCTAssertTrue(search.commit(edit, live: live))
            return search
        }
        let changes: [(inout Search.Live) -> Void] = [
            { $0.editor = UUID() }, { $0.generation = 2 }, { $0.text = "Cafe\u{301}" },
            { $0.marked = true }, { $0.restoring = true }, { $0.scope.profiles = .allEligible },
            {
                $0.generation = 2; $0.text = ""
            },
        ]
        for change in changes {
            let search = opened()
            var stale = live
            change(&stale)
            XCTAssertFalse(search.commit(clear, live: stale))
            XCTAssertNil(search.refresh(live: live).body)
        }
        let search = opened()
        let frame = search.refresh(live: live)
        XCTAssertTrue(search.commit(clear, live: live))
        XCTAssertNil(search.resolve(intent(frame, record), generation: 1, live: live))
        var applied = live
        applied.generation = 2
        XCTAssertNil(search.refresh(live: applied).body)
        applied.text = ""
        XCTAssertNil(search.refresh(live: applied).body)
    }

    func testRejectedCurrentEditsRetireTheOpening() throws {
        let (owner, _, initial, _) = try fixture()
        let changes: [(inout Search.Live) -> Void] = [
            { $0.editor = UUID() }, { $0.generation = 2 }, { $0.text = "Cafe\u{301}" },
            { $0.focused = false }, { $0.marked = true }, { $0.restoring = true },
            { $0.scope.profiles = .allEligible },
        ]
        func fresh() -> Search { Search(owner: owner, scope: initial.scope, editor: initial.editor) }
        var live = initial
        live.generation = 1
        live.text = "Café"
        let action = Search.Action(editor: live.editor, generation: 1, text: live.text, clear: false)
        for change in changes {
            let search = fresh()
            var stale = live
            change(&stale)
            XCTAssertFalse(search.commit(action, live: stale))
            XCTAssertFalse(search.commit(action, live: live))
            XCTAssertNil(search.refresh(live: initial).body)
        }
        XCTAssertFalse(fresh().commit(.init(editor: UUID(), generation: 1, text: live.text, clear: false), live: live))
        let nested = fresh()
        owner.visitSnapshot { _ in XCTAssertFalse(nested.commit(action, live: live)) }
        XCTAssertNil(nested.refresh(live: initial).body)
        live.text = ""
        XCTAssertFalse(fresh().commit(.init(editor: live.editor, generation: 1, text: "", clear: true), live: live))
        live.text = "x\0y"
        XCTAssertFalse(
            fresh().commit(.init(editor: live.editor, generation: 1, text: live.text, clear: false), live: live))
    }

    func testForeignOpeningAndIneligibleWindows() throws {
        let (owner, search, initial, _) = try fixture()
        let scope = initial.scope
        var live = initial
        live.generation = 1
        live.text = "path"
        let action = Search.Action(editor: live.editor, generation: 1, text: live.text, clear: false)
        live.scope = .init(
            window: scope.window, space: scope.space, profile: scope.profile, isPrivate: false, presentation: UUID())
        XCTAssertFalse(search.commit(action, live: live))
        for isPrivate in [true, false] {
            live.scope = .init(
                window: isPrivate ? scope.window : UUID(), space: scope.space, profile: scope.profile,
                isPrivate: isPrivate, presentation: UUID())
            let denied = Search(owner: owner, scope: live.scope, editor: live.editor)
            XCTAssertFalse(denied.commit(action, live: live))
            XCTAssertNil(denied.refresh(live: live).body)
        }
    }

    func testLiveFactsAtSelectionAndPermanentDenial() throws {
        let (owner, search, initial, record) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        var live = initial
        live.generation = 1
        live.text = "Café"
        XCTAssertTrue(
            search.commit(.init(editor: live.editor, generation: 1, text: live.text, clear: false), live: live))
        let changes: [(inout Search.Live) -> Void] = [
            { $0.editor = UUID() }, { $0.generation = 2 }, { $0.text = "Cafe\u{301}" },
            { $0.marked = true }, { $0.restoring = true }, { $0.scope.profiles = .allEligible },
        ]
        for change in changes {
            var stale = live
            change(&stale)
            let frame = search.refresh(live: live)
            XCTAssertNotNil(frame.body)
            let bytes = intent(frame, record)
            XCTAssertNil(search.resolve(bytes, generation: 1, live: stale))
            XCTAssertNil(search.resolve(bytes, generation: 1, live: live))
        }
        let frame = search.refresh(live: live)
        XCTAssertNil(search.refresh(live: initial).body)
        XCTAssertNil(search.resolve(intent(frame, record), generation: 1, live: live))
        XCTAssertNil(search.refresh(live: live).body)
    }
}
