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
    private func windows(_ owner: DesktopWorkspace, _ live: Search.Live) -> Search {
        Search(owner: owner, scope: live.scope, editor: live.editor, host: .windows)
    }

    private func typing(_ text: String, live: inout Search.Live) -> Search.Action {
        live.text = text
        live.generation += 1
        return .init(editor: live.editor, generation: live.generation, text: text, clear: false)
    }

    private func body(_ frame: Search.Frame) throws -> [String: Any] {
        let data = try XCTUnwrap(frame.body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testWindowsByteLimitAllowsBackspacingAndExplicitClear() throws {
        let (owner, mac, initial, record) = try fixture(.allEligible)
        let search = windows(owner, initial)
        let limit = String(repeating: "é", count: 256)
        var live = initial
        let first = search.refresh(live: live)
        let long = typing(limit + "x", live: &live)
        XCTAssertTrue(mac.commit(long, live: live))
        let unrestricted = mac.refresh(live: live)
        XCTAssertNotNil(unrestricted.body)
        XCTAssertNil(unrestricted.issue)
        XCTAssertTrue(search.commit(long, live: live))
        let error = search.refresh(live: live)
        XCTAssertEqual(error.issue, .queryTooLong)
        XCTAssertEqual(error.issue?.rawValue, "Search Archived Tabs is too long.")
        XCTAssertNotEqual(error.session, first.session)
        XCTAssertEqual(error.revision, 1)
        let json = try body(error)
        XCTAssertEqual(Set(json.keys), ["version", "session", "revision", "restoring", "rows"])
        XCTAssertEqual(json["restoring"] as? Bool, false)
        XCTAssertEqual((json["rows"] as? [Any])?.count, 0)
        XCTAssertNil(search.resolve(intent(first, record), generation: 0, live: initial))
        XCTAssertNil(search.resolve(intent(error, record), generation: 1, live: live))
        let again = search.refresh(live: live)
        XCTAssertEqual(again.issue, .queryTooLong)
        XCTAssertEqual(again.revision, 2)
        XCTAssertEqual(again.session, error.session)
        let backspace = typing(limit, live: &live)
        XCTAssertTrue(search.commit(backspace, live: live))
        let valid = search.refresh(live: live)
        XCTAssertNil(valid.issue)
        XCTAssertNotNil(valid.body)
        XCTAssertNotEqual(valid.session, error.session)
        let repeated = typing(limit + "x", live: &live)
        XCTAssertTrue(search.commit(repeated, live: live))
        XCTAssertEqual(search.refresh(live: live).issue, .queryTooLong)
        live.focused = false
        XCTAssertTrue(search.commit(.init(editor: live.editor, generation: 4, text: "", clear: true), live: live))
        live.generation = 4
        live.text = ""
        let reset = search.refresh(live: live)
        XCTAssertNil(reset.issue)
        XCTAssertEqual(search.resolve(intent(reset, record), generation: 4, live: live)?.record, record.id)
    }

    func testLongStatusRequiresFreshAccess() throws {
        let (owner, _, initial, _) = try fixture()
        let search = windows(owner, initial)
        var live = initial
        let action = typing(String(repeating: "a", count: 513), live: &live)
        XCTAssertTrue(search.commit(action, live: live))
        owner.visitSnapshot { _ in
            let denied = search.refresh(live: live)
            XCTAssertNil(denied.issue)
            XCTAssertNil(denied.body)
        }
        XCTAssertNil(search.refresh(live: live).body)
    }

    func testWindowsCancelsOnlyTheCurrentRestoreBeforeTypingOrClearing() throws {
        let (owner, _, initial, record) = try fixture()
        let revision = owner.revision
        let search = windows(owner, initial)
        var live = initial
        let first = search.refresh(live: live)
        var cancelled = [UInt64]()
        for token: UInt64 in [41, 42] {
            live.restoring = true
            live.restoreToken = token
            let pending = search.refresh(live: live)
            XCTAssertNil(pending.issue)
            XCTAssertEqual(try body(pending)["restoring"] as? Bool, true)
            XCTAssertNil(search.resolve(intent(pending, record), generation: live.generation, live: live))
            let action: Search.Action
            if token == 41 {
                action = typing("Café", live: &live)
            } else {
                live.focused = false
                action = .init(editor: live.editor, generation: 2, text: "", clear: true)
            }
            XCTAssertTrue(
                search.commit(action, live: live) { request in
                    XCTAssertEqual(request.editor, initial.editor)
                    XCTAssertEqual(request.scope, initial.scope)
                    XCTAssertEqual(request.generation, action.generation - 1)
                    guard live.restoreToken == request.token else { return nil }
                    cancelled.append(request.token)
                    live.restoring = false
                    live.restoreToken = nil
                    return live
                })
            live.generation = action.generation
            live.text = action.text
            XCTAssertFalse(
                search.commit(action, live: live) { _ in
                    XCTFail("replayed cancellation"); return nil
                })
            XCTAssertNil(search.resolve(intent(first, record), generation: 0, live: initial))
        }
        XCTAssertEqual(cancelled, [41, 42])
        let frame = search.refresh(live: live)
        XCTAssertEqual(search.resolve(intent(frame, record), generation: 2, live: live)?.record, record.id)
        XCTAssertEqual(owner.revision, revision)
    }

    func testCancellationRefusesChildSelectionChangeInSameSpace() throws {
        let (owner, _, initial, _) = try fixture()
        let url = try XCTUnwrap(URL(string: "https://archive.invalid/"))
        let first = AvenTab(url: url), other = AvenTab(url: url)
        try owner.mutate {
            $0.spaces[0].tabs = [first, other]
            $0.spaces[0].selectedTabID = first.id
        }
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        var live = initial
        live.scope = .init(
            window: child.id, space: initial.scope.space, profile: initial.scope.profile,
            isPrivate: false, presentation: UUID())
        let search = windows(owner, live)
        let revision = owner.revision
        live.restoring = true
        live.restoreToken = 42
        XCTAssertNotNil(search.refresh(live: live).body)
        let action = typing("next", live: &live)
        var invoked = false
        let accepted = search.commit(action, live: live) { _ in
            invoked = true
            do { try owner.mutate(in: child.id) { $0.spaces[0].selectedTabID = other.id } } catch {
                XCTFail("Child selection failed"); return nil
            }
            var current = live
            current.restoring = false
            current.restoreToken = nil
            return current
        }
        XCTAssertTrue(invoked)
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID, other.id)
        XCTAssertFalse(accepted)
        XCTAssertNil(search.refresh(live: live).body)
    }

    func testRestoreRefusalReplacementAndReentrancyCannotPublishResults() throws {
        let (owner, mac, initial, _) = try fixture()
        var live = initial
        live.restoring = true
        live.restoreToken = 23
        let action = typing("x", live: &live)
        XCTAssertFalse(
            mac.commit(action, live: live) { _ in
                XCTFail("unexpected Mac cancellation"); return nil
            })
        for change in [0, 1, 2, 3] {
            var invalid = live
            switch change {
            case 0: invalid.marked = true
            case 1: invalid.restoreToken = 0
            case 2: invalid.restoreToken = nil
            default: invalid.editor = UUID()
            }
            XCTAssertFalse(
                windows(owner, initial).commit(action, live: invalid) { _ in
                    XCTFail("unadmitted cancellation"); return nil
                })
        }
        for change in [0, 1, 2, 3, 4, 5] {
            let search = windows(owner, initial)
            var after = live
            after.restoring = false
            after.restoreToken = nil
            XCTAssertFalse(
                search.commit(action, live: live) { _ in
                    switch change {
                    case 0: return nil
                    case 1: after.restoring = true; after.restoreToken = 24
                    case 2: after.text = "replacement"
                    case 3: search.retire()
                    case 4: XCTAssertNil(search.refresh(live: initial).body)
                    default: XCTAssertFalse(search.commit(action, live: live))
                    }
                    return after
                })
            XCTAssertNil(search.refresh(live: initial).body)
        }
    }
}
