import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWindowTabMenuTests: XCTestCase {
    private typealias Root = DesktopWindowTransfer
    private let icon = "\u{E001}"

    private func setupMenu(windows: Bool = false) throws -> (ToolbarFixture, DesktopSidebarState, Root.TabMenu) {
        let fixture = try ToolbarFixture()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://background.invalid/")))
        try fixture.owner.mutate {
            $0.spaces[0].tabs.append(tab)
            $0.spaces.append(AvenSpace(name: "Other", profileID: $0.profiles[0].id))
        }
        let model = try XCTUnwrap(fixture.owner.commandSnapshot(in: nil))
        let state = DesktopSidebarState(windowID: fixture.window, spaceID: model.selectedSpaceID)
        let sample = Root.TabMenu(
            window: fixture.window, space: state.spaceID, tab: tab.id, admitted: true,
            availability: windows
                ? .windows
                : .macOS(
                    source: UUID(), revision: 1, workspace: model,
                    isPrivate: false, accessible: Set(model.profiles.map(\.id))),
            host: windows ? .windows(row: 17, duplicate: true, window: 18) : .macOS(showWindow: true))
        return (fixture, state, sample)
    }

    private func event(_ frame: Data, _ action: String, kind: String = "tabMenu") throws -> Data {
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        let content = try XCTUnwrap(envelope["content"] as? [String: Any])
        let menu = try XCTUnwrap(content[kind == "rename" ? "rename" : "tab_menu"] as? [String: Any])
        let token = try XCTUnwrap(content["sidebar_token"] as? String)
        let window = try XCTUnwrap(envelope["window"] as? String)
        let space = try XCTUnwrap(content["space"] as? String)
        XCTAssertEqual(menu["window"] as? String, window)
        XCTAssertEqual(menu["space"] as? String, space)
        XCTAssertEqual(menu["presentation"] as? String, token)
        XCTAssertNotNil(content["heading"])
        XCTAssertNotNil(content["toolbar"])
        var target = menu
        if kind != "rename" {
            let website = try XCTUnwrap(menu["websiteProfile"] as? [String: Any])
            let move = try XCTUnwrap(menu["moveTo"] as? [String: Any])
            if action.hasPrefix("choose|") { target = website }
            if action.hasPrefix("move|") || action == "new" { target = move }
        }
        let revision = try XCTUnwrap(target["revision"] as? UInt64)
        let session = try XCTUnwrap(target["session"] as? String)
        let payload =
            kind == "sidebar" ? "1|\(window)|\(space)|\(token)|\(action)" : "1|\(session)|\(revision)|\(action)"
        return try JSONSerialization.data(
            withJSONObject: [
                "version": 1, "revision": try XCTUnwrap(envelope["revision"] as? UInt64),
                "window": window, "space": space, "payload": payload, "kind": kind,
            ], options: .sortedKeys)
    }

    func testFindAndMenuUseOneWindowRevisionAndNeverSelectBackgroundRow() throws {
        for windows in [false, true] {
            let (fixture, state, initial) = try setupMenu(windows: windows)
            var sample = initial
            sample.host =
                windows
                ? .windows(
                    row: 17, duplicate: true, window: 18, split: 19, pin: 20, editing: .init(actions: 21, rename: 22))
                : .macOS(showWindow: true, split: true, pin: true, editing: true)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let before = fixture.owner.rawSnapshot
            let destination = try XCTUnwrap(before?.spaces.last?.id)
            let actions: [(String, DesktopTabMenu.Effect)] = [
                ("icon", .icon(space: sample.space, tab: sample.tab)),
                ("rename", .rename(space: sample.space, tab: sample.tab)),
                ("mute", .mute(space: sample.space, tab: sample.tab, muted: true)),
                ("pin", .pin(space: sample.space, tab: sample.tab)),
                ("split", .split(space: sample.space, tab: sample.tab)),
                ("duplicate", .duplicate(space: sample.space, tab: sample.tab)),
                ("window", .window(space: sample.space, tab: sample.tab)),
                ("move|1", .move(.move(space: sample.space, tab: sample.tab, destination: destination))),
                ("new", .move(.newSpace(space: sample.space, tab: sample.tab))),
                (
                    "choose|1",
                    .website(
                        .choose(
                            space: sample.space, tab: sample.tab, host: "background.invalid", expected: nil,
                            profile: try XCTUnwrap(before?.profiles.first?.id)))
                ),
            ]
            var stale: Data?
            for (action, effect) in actions {
                let find = Root.Find(
                    document: 1, generation: 1, queryRevision: 1, count: "", spokenCount: "",
                    previous: false, next: false, close: true, replacement: stale == nil ? "Test" : nil)
                var frame = Data()
                XCTAssertTrue(
                    root.present(state, find: find, bar: nil, headingIcon: icon, tabMenu: sample) {
                        frame = $0; return true
                    })
                if let stale { XCTAssertNil(root.resolveTabMenu(stale, state: state, current: sample)) }
                let click = try event(frame, action)
                XCTAssertNil(root.resolve(click, state: state))
                XCTAssertEqual(root.resolveTabMenu(click, state: state, current: sample), effect)
                XCTAssertNil(root.resolveTabMenu(click, state: state, current: sample))
                XCTAssertEqual(fixture.owner.rawSnapshot, before)
                stale = click
            }
        }
    }

    func testTemporarySelectionSupersedesMacSingleRowPin() throws {
        let (fixture, state, initial) = try setupMenu()
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var sample = initial
        sample.host = .macOS(showWindow: false, pin: true)
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                frame = $0; return true
            })
        let pin = try event(frame, "pin")
        let selected = try XCTUnwrap(fixture.owner.rawSnapshot?.spaces[0].selectedTabID)
        var batch = state
        batch.selection = TabSelection(spaceID: state.spaceID, ids: [selected, sample.tab])
        XCTAssertNil(root.resolveTabMenu(pin, state: batch, current: sample))
        XCTAssertFalse(
            root.present(batch, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) { _ in
                XCTFail("unexpected single-row menu"); return true
            })
        XCTAssertNil(root.resolveTabMenu(pin, state: state, current: sample))
    }

    func testRevocationAndCompetingClicksRetireBothOwners() throws {
        let (fixture, state, sample) = try setupMenu()
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var frame = Data()
        func show() throws -> Data {
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                    frame = $0; return true
                })
            return try event(frame, "new")
        }
        let model = try XCTUnwrap(fixture.owner.commandSnapshot(in: nil))
        let changes: [(inout Root.TabMenu) -> Void] = [
            { $0.admitted = false }, { $0.window = UUID() }, { $0.space = UUID() }, { $0.tab = UUID() },
            { $0.host = .macOS(showWindow: false) },
            {
                $0.availability = .macOS(
                    source: UUID(), revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id)))
            },
        ]
        for change in changes {
            let click = try show()
            var changed = sample
            change(&changed)
            XCTAssertNil(root.resolveTabMenu(click, state: state, current: changed))
            XCTAssertNil(root.resolveTabMenu(click, state: state, current: sample))
        }
        let denied = try show()
        XCTAssertNil(root.resolveTabMenu(denied, state: state, current: nil))
        XCTAssertNil(root.resolveTabMenu(denied, state: state, current: sample))
        let competing = try show()
        XCTAssertNotNil(root.resolve(try event(frame, "tab|\(sample.tab)", kind: "sidebar"), state: state))
        XCTAssertNil(root.resolveTabMenu(competing, state: state, current: sample))
        let dismissed = try show()
        root.retireTabMenu()
        XCTAssertNil(root.resolveTabMenu(dismissed, state: state, current: sample))
        let swapped = try show()
        fixture.selection.generation = UUID()
        XCTAssertNil(root.resolveTabMenu(swapped, state: state, current: sample))
        let cleared = try show()
        XCTAssertTrue(root.clear { _ in true })
        XCTAssertNil(root.resolveTabMenu(cleared, state: state, current: sample))
    }

    func testAccessChangesAndRefreshWithoutMenuRejectQueuedWindowsClicks() throws {
        let (fixture, state, sample) = try setupMenu(windows: true)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var frame = Data()
        func show() throws -> Data {
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                    frame = $0; return true
                })
            return try event(frame, "duplicate")
        }
        let ticket = try show()
        var changed = sample
        changed.host = .windows(row: 19, duplicate: true, window: 18)
        XCTAssertNil(root.resolveTabMenu(ticket, state: state, current: changed))
        XCTAssertNil(root.resolveTabMenu(ticket, state: state, current: sample))
        let previous = try show()
        XCTAssertTrue(root.present(state, find: nil, bar: nil, headingIcon: icon) { _ in true })
        XCTAssertNil(root.resolveTabMenu(previous, state: state, current: sample))
        let stale = try show()
        fixture.owner.protectedAccessChanged()
        XCTAssertNil(root.resolveTabMenu(stale, state: state, current: sample))
    }

    func testSelectedFolioAllowsMenuOnRegularBackgroundTab() throws {
        let (fixture, state, sample) = try setupMenu(windows: true)
        var folio = AvenTab(url: try XCTUnwrap(URL(string: "about:blank")))
        folio.folioID = UUID()
        try fixture.owner.mutate {
            $0.spaces[0].tabs.append(folio)
            $0.spaces[0].selectedTabID = folio.id
        }
        fixture.selection.nativePage = nil
        fixture.selection.navigation = nil
        fixture.selection.address.page = nil
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                frame = $0; return true
            })
        let action = try event(frame, "duplicate")
        XCTAssertEqual(
            root.resolveTabMenu(action, state: state, current: sample),
            .duplicate(space: state.spaceID, tab: sample.tab))
        XCTAssertEqual(fixture.owner.snapshot?.spaces[0].selectedTabID, folio.id)
    }

    func testHostEvidenceIsSampledAfterToolbarAndRevocationDuringDeliveryAborts() throws {
        let (fixture, state, sample) = try setupMenu()
        var onRead: (() -> Void)?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            onRead?()
            return fixture.selection
        }
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                frame = $0; return true
            })
        let action = try event(frame, "new")
        var admitted = true
        onRead = { admitted = false }
        XCTAssertNil(root.resolveTabMenu(action, state: state, current: admitted ? sample : nil))
        XCTAssertFalse(admitted)
        onRead = nil
        XCTAssertNil(root.resolveTabMenu(action, state: state, current: sample))
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                frame = $0
                root.retireTabMenu()
                return true
            })
        XCTAssertNil(root.resolveTabMenu(try event(frame, "new"), state: state, current: sample))
        onRead = { [weak root] in root?.retireTabMenu() }
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) { _ in
                XCTFail("Retired menu reached delivery")
                return true
            })
    }

    func testInvalidPresentationAndFailedDelivery() throws {
        let (fixture, state, sample) = try setupMenu()
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        func denied(_ bytes: Data) -> Bool { XCTFail("Unexpected delivery"); return false }
        let plain = Root(owner: fixture.owner, window: fixture.window)
        XCTAssertFalse(plain.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample, send: denied))
        XCTAssertFalse(root.present(state, find: nil, bar: nil, tabMenu: sample, send: denied))
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: fixture.owner, editCurrent: false, addingSplit: false))
        XCTAssertFalse(root.present(state, find: nil, bar: bar, headingIcon: icon, tabMenu: sample, send: denied))
        var mixed = sample
        mixed.availability = .macOS(
            source: UUID(), revision: 1, workspace: Workspace(), isPrivate: false, accessible: [])
        XCTAssertFalse(root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: mixed, send: denied))
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
        let focus = try XCTUnwrap(root.pageFocusTarget(state))
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, focusPage: focus, headingIcon: icon, tabMenu: sample, send: denied)
        )
        var frame = Data()
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: sample) {
                frame = $0; return false
            })
        XCTAssertNil(root.resolveTabMenu(try event(frame, "window"), state: state, current: sample))
    }
}

extension DesktopWindowTabMenuTests {
    private func beginRename(_ root: Root, state: DesktopSidebarState, sample: Root.TabMenu) throws -> Data {
        let find = Root.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1/2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: "Test")
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: find, bar: nil, headingIcon: icon, tabMenu: sample) {
                frame = $0
                return true
            })
        XCTAssertFalse(root.presentRename(state, rootRevision: root.revision, current: sample) { _ in true })
        let click = try event(frame, "rename")
        XCTAssertEqual(
            root.resolveTabMenu(click, state: state, current: sample), .rename(space: sample.space, tab: sample.tab))
        XCTAssertNil(root.resolveTabMenu(click, state: state, current: sample))
        return frame
    }

    private func content(_ frame: Data) throws -> NSDictionary {
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        return try XCTUnwrap(envelope["content"] as? NSDictionary)
    }

    func testRenameContinuesSidebarAndFindOnlyForCurrentWindowRevision() throws {
        for windows in [false, true] {
            let (fixture, state, initial) = try setupMenu(windows: windows)
            let original = fixture.owner.rawSnapshot
            var sample = initial
            sample.host =
                windows
                ? .windows(row: 17, duplicate: true, window: 18, editing: .init(actions: 1, rename: 2))
                : .macOS(showWindow: true, editing: true)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let previous = try content(beginRename(root, state: state, sample: sample))
            var frame = Data()
            func show(_ revision: UInt64, failed: Bool = false) -> Bool {
                root.presentRename(state, rootRevision: revision, failed: failed, current: sample) {
                    frame = $0
                    return true
                }
            }
            XCTAssertTrue(show(1))
            XCTAssertFalse(show(1))
            XCTAssertFalse(show(2))
            let current = try content(frame)
            XCTAssertNil(current["tab_menu"])
            XCTAssertEqual(current["sidebar_token"] as? String, previous["sidebar_token"] as? String)
            for field in ["sidebar", "heading"] {
                XCTAssertEqual(current[field] as? NSDictionary, previous[field] as? NSDictionary)
            }
            let toolbar = try XCTUnwrap(current["toolbar"] as? NSDictionary)
            let initialToolbar = try XCTUnwrap(previous["toolbar"] as? NSDictionary)
            XCTAssertEqual(toolbar["page"] as? UInt64, initialToolbar["page"] as? UInt64)
            XCTAssertNotEqual(toolbar["revision"] as? UInt64, initialToolbar["revision"] as? UInt64)
            let find = try XCTUnwrap(current["find"] as? NSDictionary)
            let findState = try XCTUnwrap(find["state"] as? NSDictionary)
            XCTAssertNil(findState["replace_query"])
            XCTAssertEqual(findState["count"] as? String, "1/2")
            let field = try XCTUnwrap(current["rename"] as? NSDictionary)
            let session = try XCTUnwrap(UUID(uuidString: XCTUnwrap(field["session"] as? String)))
            let draft = "  New name  "
            XCTAssertFalse(
                root.editRename(
                    rootRevision: 1, session: session, revision: 1, draft: draft, state: state, current: sample))
            XCTAssertTrue(
                root.editRename(
                    rootRevision: 2, session: session, revision: 1, draft: draft, state: state, current: sample))
            let submit = try event(frame, "submit", kind: "rename")
            XCTAssertNil(root.resolve(submit, state: state))
            XCTAssertEqual(
                root.resolveRename(submit, state: state, current: sample),
                .save(space: sample.space, tab: sample.tab, name: "New name"))
            XCTAssertNil(root.resolveRename(submit, state: state, current: sample))
            XCTAssertEqual(show(2, failed: true), windows)
            if windows {
                let retry = try XCTUnwrap(content(frame)["rename"] as? NSDictionary)
                XCTAssertEqual(retry["draft"] as? String, draft)
                XCTAssertEqual(retry["revision"] as? UInt64, 2)
                XCTAssertNil(root.resolveRename(submit, state: state, current: sample))
                XCTAssertFalse(show(2, failed: true))
                let cancel = try event(frame, "cancel", kind: "rename")
                XCTAssertEqual(root.resolveRename(cancel, state: state, current: sample), .cancel)
                XCTAssertNil(root.resolveRename(cancel, state: state, current: sample))
            }
            XCTAssertEqual(fixture.owner.rawSnapshot, original)
        }
    }

    func testRenameRechecksForegroundAfterToolbarReaderBeforeReturningProposal() throws {
        let (fixture, state, initial) = try setupMenu(windows: true)
        var sample = initial
        sample.host = .windows(row: 17, duplicate: true, window: 18, editing: .init(actions: 1, rename: 2))
        var onRead: (() -> Void)?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            onRead?()
            return fixture.selection
        }
        _ = try beginRename(root, state: state, sample: sample)
        var frame = Data()
        XCTAssertTrue(
            root.presentRename(state, rootRevision: 1, current: sample) {
                frame = $0
                return true
            })
        let submit = try event(frame, "submit", kind: "rename")
        onRead = {
            XCTAssertNil(root.resolveRename(submit, state: state, current: sample))
            sample.admitted = false
        }
        XCTAssertNil(root.resolveRename(submit, state: state, current: sample))
        XCTAssertFalse(sample.admitted)
        onRead = nil
        sample.admitted = true
        XCTAssertNil(root.resolveRename(submit, state: state, current: sample))
    }

    func testRenameRejectsRevokedAdmissionAndChangedToolbarOnDelivery() throws {
        for reason in ["refresh", "selection", "read", "send", "denial", "sibling"] {
            let (fixture, state, initial) = try setupMenu()
            var sample = initial
            sample.host = .macOS(showWindow: true, editing: true)
            var onRead: (() -> Void)?
            let root = Root(owner: fixture.owner, window: fixture.window) {
                onRead?()
                return fixture.selection
            }
            let menu = try beginRename(root, state: state, sample: sample)
            switch reason {
            case "refresh": XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
            case "selection": fixture.selection.generation = UUID()
            case "read":
                onRead = {
                    XCTAssertFalse(root.clear { _ in true })
                    root.retireTabMenu()
                }
            case "sibling": _ = root.resolve(try event(menu, "toggle", kind: "sidebar"), state: state)
            default: break
            }
            var sent = false
            XCTAssertFalse(
                root.presentRename(state, rootRevision: 1, current: sample) { _ in
                    sent = true
                    if reason == "send" { root.retireTabMenu() }
                    if reason == "denial" { sample.admitted = false }
                    return true
                }, reason)
            XCTAssertEqual(sent, reason == "send" || reason == "denial")
            onRead = nil
            sample.admitted = true
            XCTAssertFalse(root.presentRename(state, rootRevision: root.revision, current: sample) { _ in true })
        }
    }
}
