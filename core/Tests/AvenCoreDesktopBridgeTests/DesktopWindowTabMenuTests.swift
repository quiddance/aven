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
        let key = ["rename": "rename", "tabIcon": "tab_icon", "folderMenu": "folder_menu"][kind] ?? "tab_menu"
        let menu = try XCTUnwrap(content[key] as? [String: Any])
        let token = try XCTUnwrap(content["sidebar_token"] as? String)
        let window = try XCTUnwrap(envelope["window"] as? String)
        let space = try XCTUnwrap(content["space"] as? String)
        if key != "tab_icon" {
            XCTAssertEqual(menu["window"] as? String, window)
            XCTAssertEqual(menu["space"] as? String, space)
            XCTAssertEqual(menu["presentation"] as? String, token)
        }
        XCTAssertNotNil(content["heading"])
        XCTAssertNotNil(content["toolbar"])
        var target = menu
        if key == "tab_icon" {
            target = try XCTUnwrap(menu["editor"] as? [String: Any])
        } else if key == "tab_menu" {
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

    func testDeniedOrOverflowingFindBatchRetiresMenu() throws {
        enum Scenario { case fresh, denied, overflow }
        for scenario in [Scenario.fresh, .denied, .overflow] {
            let (fixture, state, menu) = try setupMenu()
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let field = Root.Find(
                document: 1, generation: 1, queryRevision: 1, count: "", spokenCount: "",
                previous: false, next: false, close: true, replacement: "")
            var frame = Data()
            XCTAssertTrue(
                root.present(state, find: field, bar: nil, headingIcon: icon, tabMenu: menu) {
                    frame = $0; return true
                })
            let click = try event(frame, "duplicate")
            if scenario == .fresh {
                XCTAssertEqual(
                    root.resolveTabMenu(click, state: state, current: menu),
                    .duplicate(space: menu.space, tab: menu.tab))
                continue
            }
            let overflow = scenario == .overflow
            let find = Root.FindOwner(host: .macOS)
            XCTAssertNotNil(find.bind(root.root, generation: 1, revision: 1, on: 1))
            let batch = try XCTUnwrap(root.beginFindBatch(find, document: 1))
            let input = try JSONSerialization.data(
                withJSONObject: [
                    "version": 1, "window": state.windowID.uuidString, "space": state.spaceID.uuidString,
                    "revision": 1, "kind": "find", "payload": #"{"generation":1,"action":"find.close"}"#,
                ], options: .sortedKeys)
            XCTAssertTrue(batch.append(input))
            if overflow { XCTAssertFalse(batch.append(Data(count: (1 << 20) + 1))) }
            root.drainFindBatch(batch, state: state, current: { (overflow, false) }) { _ in true }
            XCTAssertNil(root.resolveTabMenu(click, state: state, current: menu))
        }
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
    private func beginEditor(
        _ root: Root, state: DesktopSidebarState, sample: Root.TabMenu, changeIcon: Bool = false,
        details: Root.SidebarDetails? = nil
    ) throws -> Data {
        let find = Root.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1/2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: "Test")
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: find, bar: nil, headingIcon: icon, tabMenu: sample, sidebarDetails: details) {
                frame = $0
                return true
            })
        XCTAssertFalse(root.presentRename(state, rootRevision: root.revision, current: sample) { _ in true })
        XCTAssertFalse(root.presentTabIcon(state, rootRevision: root.revision, current: sample) { _, _ in true })
        let click = try event(frame, changeIcon ? "icon" : "rename")
        let expected: DesktopTabMenu.Effect =
            changeIcon
            ? .icon(space: sample.space, tab: sample.tab) : .rename(space: sample.space, tab: sample.tab)
        XCTAssertEqual(root.resolveTabMenu(click, state: state, current: sample), expected)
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
            let model = try XCTUnwrap(original)
            let details = Root.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: windows ? .windows : .mac,
                revokeArtwork: { _, _ in },
                macShortcut: { token, revision in
                    .init(
                        presentation: token, revision: revision, workspace: model, legacyPosition: { _ in nil },
                        available: { _ in true }, display: { _ in "⌘T" })
                }, admitted: { true })
            let previous = try content(beginEditor(root, state: state, sample: sample, details: details))
            XCTAssertNotNil(previous["counts"])
            XCTAssertNotNil(previous["new_tab_help"])
            XCTAssertNotNil(previous["artwork_style"])
            XCTAssertNil(root.artwork)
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
            XCTAssertNil(current["counts"])
            XCTAssertNil(current["new_tab_help"])
            XCTAssertNil(current["artwork_style"])
            XCTAssertNil(root.artwork)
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
        _ = try beginEditor(root, state: state, sample: sample)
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
            let menu = try beginEditor(root, state: state, sample: sample)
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

    func testTabIconPreservesPageFindAndBackgroundTargetAcrossValidationAndRetry() throws {
        for windows in [false, true] {
            let (fixture, state, initial) = try setupMenu(windows: windows)
            let original = fixture.owner.rawSnapshot
            var sample = initial
            sample.host =
                windows
                ? .windows(row: 17, duplicate: true, window: 18, editing: .init(actions: 1, rename: 2))
                : .macOS(showWindow: true, editing: true)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let previous = try content(beginEditor(root, state: state, sample: sample, changeIcon: true))
            let menu = try XCTUnwrap(previous["tab_menu"] as? NSDictionary)
            let menuSession = try XCTUnwrap(menu["session"] as? String)
            XCTAssertFalse(root.presentRename(state, rootRevision: 1, current: sample) { _ in true })
            var frame = Data()
            func show(_ revision: UInt64, failed: Bool = false) -> Bool {
                root.presentTabIcon(state, rootRevision: revision, failed: failed, current: sample) { bytes, validate in
                    frame = bytes
                    guard let wrapper = (try? self.content(bytes))?["tab_icon"] as? NSDictionary,
                        let field = wrapper["editor"] as? NSDictionary,
                        let raw = field["session"] as? String, let session = UUID(uuidString: raw)
                    else { return false }
                    XCTAssertEqual(wrapper.count, 3)
                    XCTAssertEqual(wrapper["menu"] as? String, menuSession)
                    XCTAssertEqual(wrapper["tab"] as? String, sample.tab.uuidString)
                    XCTAssertNotEqual(raw, menuSession)
                    XCTAssertFalse(root.clear { _ in true })
                    XCTAssertNil(validate(root.revision, UUID(), revision, 1, ""))
                    XCTAssertNil(validate(root.revision - 1, session, revision, 1, ""))
                    let initial = validate(root.revision, session, revision, failed ? 1 : -1, "")
                    XCTAssertEqual(initial != nil, windows)
                    return true
                }
            }
            XCTAssertTrue(show(1))
            XCTAssertFalse(show(1))
            XCTAssertFalse(show(2))
            let current = try content(frame)
            XCTAssertNil(current["tab_menu"])
            XCTAssertNil(current["rename"])
            XCTAssertEqual(current["sidebar_token"] as? String, previous["sidebar_token"] as? String)
            let toolbar = try XCTUnwrap(current["toolbar"] as? NSDictionary)
            let before = try XCTUnwrap(previous["toolbar"] as? NSDictionary)
            XCTAssertEqual(toolbar["page"] as? UInt64, before["page"] as? UInt64)
            XCTAssertNotEqual(toolbar["revision"] as? UInt64, before["revision"] as? UInt64)
            let find = try XCTUnwrap(current["find"] as? NSDictionary)
            let status = try XCTUnwrap(find["state"] as? NSDictionary)
            XCTAssertNil(status["replace_query"])
            XCTAssertEqual(status["count"] as? String, "1/2")
            let wrapper = try XCTUnwrap(current["tab_icon"] as? NSDictionary)
            let field = try XCTUnwrap(wrapper["editor"] as? NSDictionary)
            let session = try XCTUnwrap(UUID(uuidString: XCTUnwrap(field["session"] as? String)))
            func edit(_ revision: UInt64) -> UInt64? {
                root.validateTabIcon(
                    rootRevision: revision, session: session, revision: 1,
                    preset: windows ? 1 : -1, emoji: windows ? "" : "🏠", state: state, current: sample)
            }
            XCTAssertNil(edit(1))
            let old = try XCTUnwrap(edit(2))
            let ticket = try XCTUnwrap(edit(2))
            let stale = try event(frame, "save|\(old)", kind: "tabIcon")
            XCTAssertNil(root.resolveTabIcon(stale, state: state, current: sample))
            let save = try event(frame, "save|\(ticket)", kind: "tabIcon")
            XCTAssertNil(root.resolve(save, state: state))
            XCTAssertEqual(
                root.resolveTabIcon(save, state: state, current: sample),
                .save(space: state.spaceID, tab: sample.tab, icon: windows ? SpaceSymbols.presets[1].symbol : "🏠"))
            XCTAssertNil(root.resolveTabIcon(save, state: state, current: sample))
            XCTAssertNil(edit(2))
            XCTAssertEqual(show(2, failed: true), windows)
            if windows {
                let retryWrapper = try XCTUnwrap(content(frame)["tab_icon"] as? NSDictionary)
                let retry = try XCTUnwrap(retryWrapper["editor"] as? NSDictionary)
                XCTAssertEqual(retry["session"] as? String, session.uuidString)
                XCTAssertEqual(retry["revision"] as? UInt64, 2)
                XCTAssertEqual(retry["failed"] as? Bool, true)
                XCTAssertEqual((retry["icons"] as? NSDictionary)?["selected"] as? Int, 1)
                XCTAssertNil(root.resolveTabIcon(save, state: state, current: sample))
                let cancel = try event(frame, "cancel", kind: "tabIcon")
                XCTAssertEqual(root.resolveTabIcon(cancel, state: state, current: sample), .cancel)
                XCTAssertNil(root.resolveTabIcon(cancel, state: state, current: sample))
                XCTAssertFalse(show(3, failed: true))
            }
            XCTAssertEqual(fixture.owner.rawSnapshot, original)
        }
    }

    func testIconRechecksRowAndToolbarOnMountAndSubmit() throws {
        for reason in ["during", "denied", "toolbar", "retired"] {
            let (fixture, state, initial) = try setupMenu()
            var sample = initial
            sample.host = .macOS(showWindow: true, editing: true)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            _ = try beginEditor(root, state: state, sample: sample, changeIcon: true)
            var frame = Data()
            let mounted = root.presentTabIcon(state, rootRevision: 1, current: sample) { bytes, _ in
                frame = bytes
                if reason == "during" { sample.admitted = false }
                return true
            }
            XCTAssertEqual(mounted, reason != "during")
            let reset = try event(frame, "website", kind: "tabIcon")
            switch reason {
            case "denied": sample.admitted = false
            case "toolbar": fixture.selection.generation = UUID()
            case "retired": root.retireTabMenu()
            default: break
            }
            XCTAssertNil(root.resolveTabIcon(reset, state: state, current: sample))
            sample.admitted = true
            XCTAssertNil(root.resolveTabIcon(reset, state: state, current: sample))
        }
    }
}

extension DesktopWindowTabMenuTests {
    func testMacObservationCannotRestoreStaleHelpOrRevokedCounts() throws {
        let (fixture, state, _) = try setupMenu()
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let model = try XCTUnwrap(fixture.owner.snapshot)
        for revoke in [false, true] {
            var admitted = true
            let details = Root.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: .mac,
                macShortcut: { token, revision in
                    admitted = !revoke
                    return .init(
                        presentation: token, revision: revoke ? revision : revision + 1, workspace: model,
                        legacyPosition: { _ in nil }, available: { _ in true }, display: { _ in "⌘T" })
                }, admitted: { admitted })
            var frame = Data()
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, sidebarDetails: details) {
                    frame = $0
                    return true
                })
            let sent = try content(frame)
            XCTAssertNil(sent["new_tab_help"])
            XCTAssertEqual(sent["counts"] != nil, !revoke)
        }
    }

    func testSidebarDetailsAreScopedAndIndependentlyWithdrawn() throws {
        let (fixture, state, _) = try setupMenu(windows: true)
        var admitted = true
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var details = Root.SidebarDetails(
            window: fixture.window, space: state.spaceID, host: .windows, admitted: { admitted })
        var page: UInt64?
        var previous: String?
        func show(_ options: Root.SidebarDetails, counts: Bool, help: Bool) throws {
            var frame = Data()
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, sidebarDetails: options) {
                    frame = $0
                    return true
                })
            let sent = try content(frame)
            let token = try XCTUnwrap(sent["sidebar_token"] as? String)
            XCTAssertNotEqual(previous, token)
            previous = token
            let toolbar = try XCTUnwrap(sent["toolbar"] as? NSDictionary)
            let current = try XCTUnwrap(toolbar["page"] as? UInt64)
            if let page { XCTAssertEqual(current, page) }
            page = current
            for (key, expected) in [("counts", counts), ("new_tab_help", help)] {
                guard expected else { XCTAssertNil(sent[key]); continue }
                let nested = try XCTUnwrap(sent[key] as? NSDictionary)
                XCTAssertEqual(nested["window"] as? String, fixture.window.uuidString)
                XCTAssertEqual(nested["space"] as? String, state.spaceID.uuidString)
                XCTAssertEqual(nested["revision"] as? UInt64, root.revision)
                XCTAssertEqual(nested["presentation"] as? String, token)
                XCTAssertEqual(nested["style"] as? String, "windows")
                if key == "new_tab_help" { XCTAssertEqual(nested["accelerator"] as? String, "Ctrl+T") }
            }
        }
        try show(details, counts: true, help: true)
        details.counts = false
        try show(details, counts: false, help: true)
        details.counts = true
        details.newTabHelp = false
        try show(details, counts: true, help: false)
        details.newTabHelp = true
        admitted = false
        try show(details, counts: false, help: false)
        admitted = true
        let other = Root.SidebarDetails(window: UUID(), space: state.spaceID, host: .windows, admitted: { true })
        try show(other, counts: false, help: false)
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, sidebarDetails: details) { _ in
                admitted = false
                return true
            })
        XCTAssertNil(root.pageFocusTarget(state))
    }
}

extension DesktopWindowTabMenuTests {
    func testFolderMenuUsesCurrentHeaderAndNeverIssuesTabEdits() throws {
        for host in [DesktopDynamicPreview.Host.mac, .windows] {
            let (fixture, state, tab) = try setupMenu(windows: host == .windows)
            let folder = AvenFolder(name: "Source")
            let target = AvenFolder(name: "Same")
            try fixture.owner.mutate { $0.spaces[0].folders = [folder, AvenFolder(name: "Same"), target] }
            let original = fixture.owner.rawSnapshot
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            var ticket: UInt64 = 1
            let read: Root.FolderMenuReader = { token in
                .init(
                    window: state.windowID, space: state.spaceID, presentation: token, folder: folder.id,
                    host: host, ticket: ticket, admitted: true, isPrivate: false, editing: false, sharing: false)
            }
            var frame = Data()
            func show(_ command: String) throws -> Data {
                XCTAssertTrue(
                    root.present(state, find: nil, bar: nil, headingIcon: icon, folderMenu: read) {
                        frame = $0
                        return true
                    })
                return try event(frame, command, kind: "folderMenu")
            }
            let stale = try show("remove")
            let move = try show("move|1")
            XCTAssertNil(root.resolveFolderMenu(stale, state: state, current: read))
            XCTAssertEqual(root.resolveFolderMenu(move, state: state, current: read)?.action, .move(under: target.id))
            XCTAssertNil(root.resolveFolderMenu(move, state: state, current: read))
            let rename = try show("rename")
            XCTAssertEqual(root.resolveFolderMenu(rename, state: state, current: read)?.action, .rename)
            XCTAssertFalse(root.presentRename(state, rootRevision: root.revision, current: tab) { _ in true })
            let replacement = try show("icon")
            ticket += 1
            XCTAssertNil(root.resolveFolderMenu(replacement, state: state, current: read))
            ticket -= 1
            XCTAssertNil(root.resolveFolderMenu(replacement, state: state, current: read))
            let sibling = try show("remove")
            let header = try content(frame)
            let token = try XCTUnwrap(header["sidebar_token"] as? String)
            let payload = "1|\(state.windowID)|\(state.spaceID)|\(token)|folder|\(folder.id)"
            let click = try JSONSerialization.data(
                withJSONObject: [
                    "version": 1, "revision": root.revision, "window": state.windowID.uuidString,
                    "space": state.spaceID.uuidString, "payload": payload, "kind": "sidebar",
                ], options: .sortedKeys)
            XCTAssertNotNil(root.resolve(click, state: state))
            XCTAssertNil(root.resolveFolderMenu(sibling, state: state, current: read))
            XCTAssertFalse(root.present(state, find: nil, bar: nil, folderMenu: read) { _ in true })
            XCTAssertFalse(
                root.present(state, find: nil, bar: nil, headingIcon: icon, tabMenu: tab, folderMenu: read) { _ in true
                })
            XCTAssertEqual(original, fixture.owner.rawSnapshot)
        }
    }

    func testFolderMenuRechecksAdmissionAfterToolbarReadAndSend() throws {
        let (fixture, state, _) = try setupMenu(windows: true)
        let folder = AvenFolder(name: "Source")
        try fixture.owner.mutate { $0.spaces[0].folders = [folder] }
        var revokeOnRead = false
        var admitted = true
        let root = Root(owner: fixture.owner, window: fixture.window) {
            if revokeOnRead { admitted = false }
            return fixture.selection
        }
        let read: Root.FolderMenuReader = { token in
            .init(
                window: state.windowID, space: state.spaceID, presentation: token, folder: folder.id,
                host: .windows, ticket: 1, admitted: admitted, isPrivate: false, editing: false, sharing: false)
        }
        revokeOnRead = true
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, folderMenu: read) { _ in
                XCTFail("Revoked folder reached the native host")
                return true
            })
        revokeOnRead = false
        admitted = true
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, folderMenu: read) { _ in
                root.retireFolderMenu()
                return true
            })
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: icon, folderMenu: read) {
                frame = $0
                return true
            })
        let click = try event(frame, "remove", kind: "folderMenu")
        revokeOnRead = true
        XCTAssertNil(root.resolveFolderMenu(click, state: state, current: read))
        revokeOnRead = false
        admitted = true
        XCTAssertNil(root.resolveFolderMenu(click, state: state, current: read))
    }

    func testFolderReaderCanRevokeOnlySidebarDetailsBeforeSendOrAcceptance() throws {
        let (fixture, state, _) = try setupMenu(windows: true)
        let folder = AvenFolder(name: "Source")
        try fixture.owner.mutate { $0.spaces[0].folders = [folder] }
        for revoke in [2, 3] {
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            var admitted = true
            var reads = 0
            var sent = false
            let details = Root.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: .windows, admitted: { admitted })
            let read: Root.FolderMenuReader = { token in
                reads += 1
                if reads == revoke { admitted = false }
                return .init(
                    window: state.windowID, space: state.spaceID, presentation: token, folder: folder.id,
                    host: .windows, ticket: 1, admitted: true, isPrivate: false, editing: false, sharing: false)
            }
            XCTAssertFalse(
                root.present(
                    state, find: nil, bar: nil, headingIcon: icon, folderMenu: read, sidebarDetails: details
                ) { frame in
                    sent = true
                    XCTAssertTrue(admitted)
                    XCTAssertNotNil((try? self.content(frame))?["counts"])
                    return true
                })
            XCTAssertEqual(reads, revoke)
            XCTAssertEqual(sent, revoke == 3)
            XCTAssertNil(root.pageFocusTarget(state))
        }
    }

    func testFolderReaderReplacingToolbarGenerationConsumesMenu() throws {
        let (fixture, state, _) = try setupMenu(windows: true)
        let folder = AvenFolder(name: "Source")
        try fixture.owner.mutate { $0.spaces[0].folders = [folder] }
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let read: Root.FolderMenuReader = { token in
            .init(
                window: state.windowID, space: state.spaceID, presentation: token, folder: folder.id,
                host: .windows, ticket: 1, admitted: true, isPrivate: false, editing: false, sharing: false)
        }
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: icon, folderMenu: read) {
                frame = $0
                return true
            })
        let click = try event(frame, "remove", kind: "folderMenu")
        let original = fixture.selection.generation
        XCTAssertNil(
            root.resolveFolderMenu(click, state: state) { token in
                fixture.selection.generation = UUID()
                return read(token)
            })
        XCTAssertNotEqual(original, fixture.selection.generation)
        fixture.selection.generation = original
        XCTAssertNil(root.resolveFolderMenu(click, state: state, current: read))
    }
}

extension DesktopWindowTabMenuTests {
    func testArtworkHasSeparateBuffersAndOnlyCurrentRootCanRevoke() throws {
        let (fixture, state, tab) = try setupMenu()
        let pixel = Data([137, 80, 78, 71, 13, 10, 26, 10])
        try fixture.owner.mutate { $0.spaces[0].tabs[1].faviconData = pixel }
        let model = try XCTUnwrap(fixture.owner.snapshot)
        let profile = model.spaces[0].profileID
        for host in [DesktopDynamicPreview.Host.mac, .windows] {
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: host)
            var revoked = [UUID]()
            let details = Root.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: host,
                revokeArtwork: { _, token in revoked.append(token) }, admitted: { true })
            func show() throws -> Root.Artwork {
                var frame = Data()
                XCTAssertTrue(
                    root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) {
                        frame = $0
                        return true
                    })
                let grant = try XCTUnwrap(root.artwork)
                let sent = try content(frame)
                XCTAssertEqual(sent["artwork_style"] as? String, host.rawValue)
                XCTAssertEqual(sent["sidebar_token"] as? String, grant.presentation.uuidString)
                XCTAssertEqual(grant.revision, root.revision)
                XCTAssertFalse(String(decoding: frame, as: UTF8.self).contains(pixel.base64EncodedString()))
                return grant
            }
            let first = try show()
            let request = Root.ArtworkRequest(tab: tab.tab, profile: profile, role: .regular, revision: 1)
            var image: DesktopSidebarIcon?
            XCTAssertTrue(
                root.deliverArtwork(first, request: request, current: { source }) {
                    image = $0
                    return true
                })
            let value = try XCTUnwrap(image)
            XCTAssertEqual(value.image, pixel)
            let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: value.metadata) as? NSDictionary)
            XCTAssertEqual(metadata["presentation"] as? String, first.presentation.uuidString)
            XCTAssertEqual(metadata["tab"] as? String, tab.tab.uuidString)
            XCTAssertFalse(root.deliverArtwork(first, request: request, current: { source }) { _ in true })
            XCTAssertTrue(revoked.isEmpty)
            let next = try show()
            root.retireArtwork(first)
            XCTAssertFalse(root.deliverArtwork(first, request: request, current: { source }) { _ in true })
            XCTAssertEqual(revoked, [first.presentation])
            XCTAssertTrue(root.artwork === next)
            XCTAssertFalse(
                root.deliverArtwork(next, request: request, current: { source }) { _ in
                    fixture.selection.generation = UUID()
                    return true
                })
            XCTAssertNil(root.artwork)
            XCTAssertEqual(revoked, [first.presentation, next.presentation])
            XCTAssertEqual(fixture.owner.snapshot, model)
        }
    }

    func testArtworkRevokesProvisionalAndRejectedCurrentDeliveries() throws {
        let (fixture, state, tab) = try setupMenu(windows: true)
        let model = try XCTUnwrap(fixture.owner.snapshot)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var admitted = true
        var revoked = [UInt64]()
        let details = Root.SidebarDetails(
            window: fixture.window, space: state.spaceID, host: .windows,
            revokeArtwork: { revision, _ in
                revoked.append(revision)
                XCTAssertFalse(root.clear { _ in true })
            }, admitted: { admitted })
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) { _ in
                admitted = false
                return true
            })
        XCTAssertNil(root.artwork)
        XCTAssertEqual(revoked, [1])
        admitted = true
        for failure in 0...4 {
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) { _ in true })
            let grant = try XCTUnwrap(root.artwork)
            let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .windows)
            let profile = model.spaces[0].profileID
            XCTAssertTrue(
                root.deliverArtwork(
                    grant, request: .init(tab: tab.tab, profile: profile, role: .regular, revision: 1),
                    current: { source }
                ) { _ in true })
            let request = Root.ArtworkRequest(
                tab: tab.tab, profile: failure == 0 ? UUID() : profile,
                role: failure == 1 ? .pin : .regular, revision: 2)
            var calls = 0
            XCTAssertFalse(
                root.deliverArtwork(
                    grant, request: request,
                    current: {
                        calls += 1
                        return failure == 2 || (failure == 3 && calls == 2) ? nil : source
                    }
                ) { _ in
                    XCTAssertTrue(failure >= 3)
                    return failure != 4
                })
            XCTAssertNil(root.artwork)
            XCTAssertEqual(revoked.last, grant.revision)
        }
    }
}

#if os(macOS)
    extension DesktopWindowTabMenuTests {
        @MainActor
        func testMacArtworkRechecksOwnershipAfterPreparation() async throws {
            let (fixture, state, tab) = try setupMenu()
            let png = try XCTUnwrap(
                Data(
                    base64Encoded:
                        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPQzH35HwAEwQJ/2rGPqAAAAABJRU5ErkJggg=="
                ))
            try fixture.owner.mutate { $0.spaces[0].tabs[1].faviconData = png }
            let profile = try XCTUnwrap(fixture.owner.snapshot?.spaces[0].profileID)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .mac)
            var revoked = [UUID]()
            let details = Root.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: .mac,
                revokeArtwork: { _, token in revoked.append(token) }, admitted: { true })
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) { _ in true })
            let grant = try XCTUnwrap(root.artwork)
            for revision in UInt64(1)...2 {
                var reads = 0
                var image: Data?
                let sent = await root.deliverMacArtwork(
                    grant, request: .init(tab: tab.tab, profile: profile, role: .regular, revision: revision),
                    current: {
                        reads += 1
                        if revision == 2 && reads == 2 { root.retireArtwork(grant) }
                        return source
                    },
                    send: {
                        image = $0.image; return true
                    })
                XCTAssertGreaterThanOrEqual(reads, 2)
                XCTAssertEqual(sent, revision == 1)
                XCTAssertEqual(image, revision == 1 ? png : nil)
            }
            XCTAssertEqual(revoked, [grant.presentation])
        }
    }
#endif

extension DesktopWindowTabMenuTests {
    func testOrdinaryArtworkSlotLimitKeepsEarlierRowsAndEssentials() throws {
        let fixture = try ToolbarFixture()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        var tile = AvenTab(url: url, title: "Essential", pinned: true)
        tile.essential = true
        let rows = (0...256).map { _ in AvenTab(url: url) }
        try fixture.owner.mutate {
            $0.spaces[0].tabs.insert(tile, at: 0)
            $0.spaces[0].tabs.append(contentsOf: rows)
        }
        let model = try XCTUnwrap(fixture.owner.snapshot)
        let state = DesktopSidebarState(windowID: fixture.window, spaceID: model.selectedSpaceID)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .windows)
        var revoked = false
        let details = Root.SidebarDetails(
            window: fixture.window, space: state.spaceID, host: .windows,
            revokeArtwork: { _, _ in revoked = true }, admitted: { true })
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) { _ in true })
        let grant = try XCTUnwrap(root.artwork)
        let profile = model.spaces[0].profileID
        var sent = 0
        func deliver(_ page: AvenTab, revision: UInt64 = 1) -> Bool {
            root.deliverArtwork(
                grant,
                request: .init(
                    tab: page.id, profile: profile, role: page.isEssential ? nil : .regular, revision: revision),
                current: { source }
            ) { _ in
                sent += 1; return true
            }
        }
        XCTAssertTrue(deliver(tile))
        for row in rows.prefix(256) { XCTAssertTrue(deliver(row)) }
        XCTAssertFalse(deliver(rows[256]))
        XCTAssertEqual(sent, 257)
        XCTAssertTrue(deliver(rows[0], revision: 2))
        XCTAssertTrue(deliver(tile, revision: 2))
        XCTAssertFalse(revoked)
        XCTAssertFalse(
            root.deliverArtwork(
                grant, request: .init(tab: rows[256].id, profile: UUID(), role: .regular, revision: 2),
                current: { source }
            ) { _ in true })
        XCTAssertTrue(revoked)
    }

    func testRetireInsideArtworkSendWaitsForNativeInstallation() throws {
        let (fixture, state, tab) = try setupMenu(windows: true)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let profile = try XCTUnwrap(fixture.owner.snapshot?.spaces[0].profileID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .windows)
        for duringFrame in [true, false] {
            var installed: UUID?
            var revocations = 0
            let details = Root.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: .windows,
                revokeArtwork: { _, token in
                    XCTAssertEqual(installed, token)
                    installed = nil
                    revocations += 1
                }, admitted: { true })
            let presented = root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) { _ in
                guard let grant = root.artwork else { return false }
                if duringFrame { root.retireArtwork(grant) }
                installed = grant.presentation
                return true
            }
            XCTAssertEqual(presented, !duringFrame)
            if !duringFrame {
                let grant = try XCTUnwrap(root.artwork)
                XCTAssertFalse(
                    root.deliverArtwork(
                        grant, request: .init(tab: tab.tab, profile: profile, role: .regular, revision: 1),
                        current: { source }
                    ) { _ in
                        root.retireArtwork(grant)
                        XCTAssertEqual(revocations, 0)
                        return true
                    })
            }
            XCTAssertNil(installed)
            XCTAssertNil(root.artwork)
            XCTAssertEqual(revocations, 1)
        }
    }
}

#if os(macOS)
    extension DesktopWindowTabMenuTests {
        @MainActor
        func testMacArtworkCancelledDuringFinalReads() async throws {
            let (fixture, state, tab) = try setupMenu()
            let png = try XCTUnwrap(
                Data(
                    base64Encoded:
                        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPQzH35HwAEwQJ/2rGPqAAAAABJRU5ErkJggg=="
                ))
            try fixture.owner.mutate { $0.spaces[0].tabs[1].faviconData = png }
            let profile = try XCTUnwrap(fixture.owner.snapshot?.spaces[0].profileID)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            for cancelAt in [3, 4] {
                var revoked = false
                let details = Root.SidebarDetails(
                    window: fixture.window, space: state.spaceID, host: .mac,
                    revokeArtwork: { _, _ in revoked = true }, admitted: { true })
                XCTAssertTrue(
                    root.present(state, find: nil, bar: nil, headingIcon: icon, sidebarDetails: details) { _ in true })
                let grant = try XCTUnwrap(root.artwork)
                let result = await Task { @MainActor in
                    var reads = 0
                    var sent = false
                    let accepted = await root.deliverMacArtwork(
                        grant, request: .init(tab: tab.tab, profile: profile, role: .regular, revision: 1),
                        current: {
                            reads += 1
                            if reads == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
                            return .init(state: state, admitted: true, host: .mac)
                        },
                        send: { _ in
                            sent = true; return true
                        })
                    return (reads, sent, accepted)
                }.value
                XCTAssertEqual(result.0, cancelAt)
                XCTAssertEqual(result.1, cancelAt == 4)
                XCTAssertFalse(result.2)
                XCTAssertTrue(revoked)
                XCTAssertNil(root.artwork)
            }
        }
    }
#endif
