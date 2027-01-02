import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWindowToolbarTests: XCTestCase {
    private typealias Root = DesktopWindowTransfer

    private func state(_ fixture: ToolbarFixture) throws -> DesktopSidebarState {
        .init(windowID: fixture.window, spaceID: try XCTUnwrap(fixture.owner.snapshot?.selectedSpaceID))
    }

    private func event(_ frame: Data, _ action: String, revision: UInt64? = nil) throws -> Data {
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        let content = try XCTUnwrap(outer["content"] as? [String: Any])
        let toolbar = try XCTUnwrap(content["toolbar"] as? [String: Any])
        let window = try XCTUnwrap(outer["window"] as? String)
        let space = try XCTUnwrap(content["space"] as? String)
        let original = try XCTUnwrap(outer["revision"] as? UInt64)
        XCTAssertEqual(toolbar["window"] as? String, window)
        XCTAssertEqual(toolbar["version"] as? Int, 1)
        let key = action == "edit-current" ? "address" : "navigation"
        let control = try XCTUnwrap(toolbar[key] as? [String: Any])
        let token = try XCTUnwrap(control["token"] as? String)
        return try JSONSerialization.data(
            withJSONObject: [
                "version": 1, "window": window, "space": space, "revision": revision ?? original,
                "kind": "toolbar", "payload": "1|\(window)|\(token)|\(action)",
            ], options: .sortedKeys)
    }

    func testCurrentActionsAndRetiredTokens() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var frame = Data()
        for (index, action) in ["edit-current", "back", "forward", "stop", "reload"].enumerated() {
            let target = fixture.prepare(index)
            let old = frame
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil) {
                    frame = $0; return true
                })
            if index > 0 {
                XCTAssertNil(root.resolve(try event(old, "back"), state: state))
                XCTAssertNil(root.resolve(try event(old, "back", revision: root.revision), state: state))
            }
            let click = try event(frame, action)
            guard case .toolbar(let actual) = root.resolve(click, state: state) else { return XCTFail() }
            XCTAssertEqual(actual, target)
            XCTAssertNil(root.resolve(click, state: state))
            XCTAssertNil(root.resolve(try event(frame, index == 0 ? "back" : "edit-current"), state: state))
        }
    }

    func testRevocationFailedDeliveryAndIsolation() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        var admitted = true
        let root = Root(owner: fixture.owner, window: fixture.window) { admitted ? fixture.selection : nil }
        var frame = Data()
        func capture(_ data: Data) -> Bool { frame = data; return true }
        XCTAssertTrue(root.present(state, find: nil, bar: nil, send: capture))
        let click = try event(frame, "back")
        let peer = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        XCTAssertTrue(peer.present(state, find: nil, bar: nil, send: capture))
        XCTAssertNil(peer.resolve(click, state: state))
        admitted = false
        XCTAssertNil(root.resolve(click, state: state))
        admitted = true
        XCTAssertNil(root.resolve(click, state: state))
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) {
                frame = $0; return false
            })
        XCTAssertNil(root.resolve(try event(frame, "edit-current"), state: state))
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) {
                frame = $0; fixture.selection.generation = UUID(); return true
            })
        XCTAssertNil(root.resolve(try event(frame, "edit-current"), state: state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil, send: capture))
        XCTAssertTrue(root.clear { _ in true })
        XCTAssertNil(root.resolve(try event(frame, "back", revision: root.revision), state: state))
        admitted = false
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) { _ in
                XCTFail(); return true
            })
    }

    func testSelectionReadCannotMixRootRevisions() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        var onRead: (() -> Void)?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            onRead?()
            return fixture.selection
        }
        onRead = { fixture.owner.protectedAccessChanged() }
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) { _ in
                XCTFail(); return true
            })
        onRead = nil
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil) {
                frame = $0; return true
            })
        let click = try event(frame, "edit-current")
        onRead = {
            XCTAssertFalse(
                root.clear { _ in
                    XCTFail(); return true
                })
            XCTAssertNil(root.resolve(click, state: state))
            fixture.owner.protectedAccessChanged()
        }
        XCTAssertNil(root.resolve(click, state: state))
        onRead = nil
        XCTAssertNil(root.resolve(click, state: state))
        fixture.selection.address.window = UUID()
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) { _ in
                XCTFail(); return true
            })
    }
}

extension DesktopWindowToolbarTests {
    private func find(_ generation: UInt64, seed: Bool = true) -> Root.Find {
        .init(
            document: generation, generation: generation, queryRevision: 1, count: "1 of 2",
            spokenCount: "Match 1 of 2", previous: true, next: true, close: true, replacement: seed ? "seed" : nil)
    }

    private func reload(_ fixture: ToolbarFixture) throws {
        let id = try XCTUnwrap(fixture.selection.navigation?.identity)
        let document = UUID()
        fixture.selection.generation = UUID()
        fixture.selection.address.page?.document = document
        fixture.selection.navigation?.identity = .init(
            window: id.window, tab: id.tab, profile: id.profile, page: id.page, document: document, epoch: id.epoch)
    }

    func testContinuingFindRejectsSameURLReplacementAndMissingPage() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        XCTAssertTrue(root.present(state, find: find(1), bar: nil) { _ in true })
        XCTAssertTrue(root.present(state, find: find(1, seed: false), bar: nil) { _ in true })
        try reload(fixture)
        XCTAssertFalse(
            root.present(state, find: find(1, seed: false), bar: nil) { _ in
                XCTFail(); return true
            })
        XCTAssertTrue(root.present(state, find: find(2), bar: nil) { _ in true })
        try fixture.owner.mutate {
            $0.spaces[0].tabs = []
            $0.spaces[0].selectedTabID = nil
        }
        fixture.selection.address.page = nil
        fixture.selection.navigation = nil
        fixture.selection.nativePage = nil
        XCTAssertFalse(
            root.present(state, find: find(3), bar: nil) { _ in
                XCTFail(); return true
            })
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
    }

    func testToolbarConsumptionKeepsFindUntilDocumentChanges() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let owner = Root.FindOwner(host: .windows)
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: find(1), bar: nil) {
                frame = $0; return true
            })
        XCTAssertNotNil(owner.bind(root.root, generation: 1, revision: 1, on: 1))
        XCTAssertNotNil(root.resolve(try event(frame, "back"), state: state))
        func deliver(_ revision: UInt64) throws -> Root.Result? {
            let payload = #"{"generation":1,"edit":"updated\#(revision)","query_revision":\#(revision)}"#
            let envelope: [String: Any] = [
                "kind": "find", "payload": payload, "window": state.windowID.uuidString,
                "space": state.spaceID.uuidString, "version": 1, "revision": root.revision,
            ]
            let bytes = try JSONSerialization.data(withJSONObject: envelope, options: .sortedKeys)
            return root.resolve(bytes, state: state, findOwner: owner, document: 1)
        }
        guard case .find(.apply) = try deliver(2) else { return XCTFail() }
        let original = fixture.selection
        try reload(fixture)
        XCTAssertNil(try deliver(3))
        fixture.selection = original
        XCTAssertNil(try deliver(3))
        XCTAssertEqual(owner.revision, 2)
    }

    func testPageFocusRequiresTheSameWindowAndRetainedDocumentOnce() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let other = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        func reject(_ data: Data) -> Bool {
            XCTFail("Stale focus reached the host")
            return false
        }
        XCTAssertNil(root.pageFocusTarget(state))
        for candidate in [root, other] {
            XCTAssertTrue(candidate.present(state, find: find(1), bar: nil) { _ in true })
        }
        let target = try XCTUnwrap(root.pageFocusTarget(state))
        XCTAssertFalse(other.present(state, find: nil, bar: nil, focusPage: target, send: reject))
        var bytes = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, focusPage: target) {
                bytes = $0
                return true
            })
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let content = try XCTUnwrap(frame["content"] as? [String: Any])
        XCTAssertEqual(content["focus_page"] as? UInt64, 1)
        XCTAssertFalse(root.present(state, find: nil, bar: nil, focusPage: target, send: reject))
        XCTAssertNil(root.pageFocusTarget(state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
        let stale = try XCTUnwrap(root.pageFocusTarget(state))
        try reload(fixture)
        XCTAssertFalse(root.present(state, find: nil, bar: nil, focusPage: stale, send: reject))
        XCTAssertNil(root.pageFocusTarget(state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
        let retired = try XCTUnwrap(root.pageFocusTarget(state))
        XCTAssertTrue(root.clear { _ in true })
        XCTAssertFalse(root.present(state, find: nil, bar: nil, focusPage: retired, send: reject))
    }
}

extension DesktopWindowToolbarTests {
    func testHeadingUsesTheSidebarTokenAndConsumesTheFrameWithoutLosingFind() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let name = "Team \"A\" / 東京"
        try fixture.owner.mutate { $0.spaces[0].name = name }
        var frame = Data()
        func capture(_ data: Data) -> Bool { frame = data; return true }
        func content() throws -> [String: Any] {
            let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
            return try XCTUnwrap(outer["content"] as? [String: Any])
        }
        func pins(_ flag: Int) throws -> Data {
            let token = try XCTUnwrap(content()["sidebar_token"] as? String)
            let payload = "1|\(fixture.window)|\(state.spaceID)|\(token)|pins|\(flag)"
            return try JSONSerialization.data(
                withJSONObject: [
                    "kind": "sidebar", "payload": payload, "version": 1, "revision": root.revision,
                    "window": fixture.window.uuidString, "space": state.spaceID.uuidString,
                ], options: .sortedKeys)
        }
        XCTAssertTrue(root.present(state, find: nil, bar: nil, send: capture))
        XCTAssertNil(try content()["heading"])
        XCTAssertNil(root.resolve(try pins(0), state: state))

        for (index, icon) in ["\u{E000}", "\u{F8FF}"].enumerated() {
            XCTAssertTrue(
                root.present(state, find: find(1, seed: index == 0), bar: nil, headingIcon: icon, send: capture))
            let heading = try XCTUnwrap(content()["heading"] as? [String: Any])
            XCTAssertEqual(heading["name"] as? String, name)
            XCTAssertEqual(heading["icon"] as? String, icon)
            XCTAssertEqual(heading["collapsed"] as? Bool, index == 1)
            XCTAssertNil(root.resolve(try pins(1 - index), state: state))
            let click = try pins(index)
            let back = try event(frame, "back")
            guard case .sidebar(.workspace(.togglePins, let space)) = root.resolve(click, state: state) else {
                return XCTFail()
            }
            XCTAssertEqual(space, state.spaceID)
            XCTAssertNil(root.resolve(click, state: state))
            XCTAssertNil(root.resolve(back, state: state))
            XCTAssertNil(root.pageFocusTarget(state))
            try fixture.owner.regularSidebarAction(in: nil, expectedSpace: space, kind: 0, item: nil, anchor: nil)
        }
    }

    func testHeadingRejectsInvalidGlyphMissingToolbarAndRevocationBeforeSend() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let plain = Root(owner: fixture.owner, window: fixture.window)
        func denied(_ data: Data) -> Bool { XCTFail("Unapproved heading delivered"); return false }
        XCTAssertFalse(plain.present(state, find: nil, bar: nil, headingIcon: "\u{E001}", send: denied))
        var revoke = false
        let root = Root(owner: fixture.owner, window: fixture.window) {
            if revoke { fixture.owner.protectedAccessChanged() }
            return fixture.selection
        }
        for icon in ["", "A", "\u{F900}", "\u{E001}\u{FE0F}", "\u{E001}\u{E002}"] {
            XCTAssertFalse(root.present(state, find: nil, bar: nil, headingIcon: icon, send: denied))
        }
        revoke = true
        XCTAssertFalse(root.present(state, find: nil, bar: nil, headingIcon: "\u{E001}", send: denied))
    }

    #if !os(Windows)
        func testProtectedSpaceNeverPublishesAHeading() throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("workspace.json")
            var workspace = Workspace()
            workspace.version = 2
            workspace.spaces[0].protection = .init(method: .password)
            try JSONEncoder().encode(workspace).write(to: path)
            let owner = try DesktopWorkspace(path: path.path, supportsProtection: true)
            try owner.enableProtection()
            let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
            let selection = DesktopToolbarBinding.Selection(
                generation: UUID(), nativePage: nil,
                address: .init(window: state.windowID, isPrivate: false, epoch: UUID(), page: nil), navigation: nil)
            let root = Root(owner: owner, window: state.windowID) { selection }
            func denied(_ data: Data) -> Bool { XCTFail("Protected content delivered"); return false }
            XCTAssertFalse(root.present(state, find: nil, bar: nil, headingIcon: "\u{E001}", send: denied))
            let prompt = Root.EmptySearch(title: "Search or enter a URL", width: 400)
            XCTAssertFalse(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: denied))
            let request = try owner.beginSpaceAuthentication(in: nil, space: state.spaceID)
            try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
            XCTAssertFalse(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: denied))
            XCTAssertFalse(root.present(state, find: nil, bar: nil, headingIcon: "\u{E001}", send: denied))
        }
    #endif

    func testHeadingUsesChildSelectionAndRejectsStaleSpace() throws {
        let fixture = try ToolbarFixture()
        let owner = fixture.owner
        let primary = try state(fixture)
        let profile = try XCTUnwrap(owner.snapshot?.profiles.first?.id)
        let other = AvenSpace(name: "Child Space", profileID: profile)
        try owner.mutate { $0.spaces.append(other) }
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        try owner.selectRegularWindow(id: child.id, action: Action.selectSpace.rawValue, target: other.id.uuidString)
        let state = DesktopSidebarState(windowID: child.id, spaceID: other.id)
        let selection = DesktopToolbarBinding.Selection(
            generation: UUID(), nativePage: nil,
            address: .init(window: child.id, isPrivate: false, epoch: UUID(), page: nil), navigation: nil)
        let root = Root(owner: owner, window: child.id) { selection }
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, headingIcon: "\u{F063}") {
                frame = $0; return true
            })
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        let content = try XCTUnwrap(outer["content"] as? [String: Any])
        let heading = try XCTUnwrap(content["heading"] as? [String: Any])
        XCTAssertEqual(heading["name"] as? String, other.name)
        try owner.selectRegularWindow(
            id: child.id, action: Action.selectSpace.rawValue, target: primary.spaceID.uuidString)
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: "\u{F063}") { _ in
                XCTFail(); return true
            })
    }
}

extension DesktopWindowToolbarTests {
    private func emptyEvent(_ frame: Data, payload: String? = nil) throws -> Data {
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        let content = try XCTUnwrap(outer["content"] as? [String: Any])
        let token = try XCTUnwrap(content["sidebar_token"] as? String)
        let envelope: [String: Any] = [
            "version": 1, "kind": "empty", "payload": payload ?? token, "window": try XCTUnwrap(outer["window"]),
            "space": try XCTUnwrap(content["space"]), "revision": try XCTUnwrap(outer["revision"]),
        ]
        return try JSONSerialization.data(withJSONObject: envelope, options: .sortedKeys)
    }

    func testEmptySearchConsumesOnlyTheCurrentOptedInFrame() throws {
        let fixture = try ToolbarFixture.empty()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var frame = Data()
        func capture(_ data: Data) -> Bool { frame = data; return true }
        XCTAssertTrue(root.present(state, find: nil, bar: nil, send: capture))
        XCTAssertNil(root.resolve(try emptyEvent(frame), state: state))
        var previous = try emptyEvent(frame)
        for prompt in [
            Root.EmptySearch(title: "Search or enter a URL (⌘T)", width: 33),
            Root.EmptySearch(title: "Search or enter a URL", width: 65535),
        ] {
            XCTAssertTrue(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: capture))
            let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
            let content = try XCTUnwrap(outer["content"] as? [String: Any])
            let empty = try XCTUnwrap(content["empty"] as? [String: Any])
            XCTAssertEqual(empty["title"] as? String, prompt.title)
            XCTAssertEqual(empty["width"] as? Int, prompt.width)
            XCTAssertNil(root.resolve(previous, state: state))
            let token = try XCTUnwrap(content["sidebar_token"] as? String)
            for invalid in ["", UUID().uuidString, token + "|new"] {
                XCTAssertNil(root.resolve(try emptyEvent(frame, payload: invalid), state: state))
            }
            previous = try emptyEvent(frame)
            guard case .sidebar(.command(.newTab)) = root.resolve(previous, state: state) else { return XCTFail() }
            XCTAssertNil(root.resolve(previous, state: state))
            XCTAssertNil(root.resolve(try event(frame, "edit-current"), state: state))
        }
    }

    func testEmptySearchRejectsStaleNativeAndWorkspaceSelections() throws {
        let fixture = try ToolbarFixture.empty()
        let state = try state(fixture)
        var onRead: (() -> Void)?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            onRead?()
            return fixture.selection
        }
        let prompt = Root.EmptySearch(title: "Search or enter a URL", width: 400)
        var frame = Data()
        func capture(_ data: Data) -> Bool { frame = data; return true }
        XCTAssertTrue(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: capture))
        let original = fixture.selection
        fixture.selection.generation = UUID()
        XCTAssertNil(root.resolve(try emptyEvent(frame), state: state))
        fixture.selection = original
        XCTAssertNil(root.resolve(try emptyEvent(frame), state: state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: capture))
        let click = try emptyEvent(frame)
        onRead = {
            XCTAssertNil(root.resolve(click, state: state))
            fixture.owner.protectedAccessChanged()
        }
        XCTAssertNil(root.resolve(click, state: state))
        onRead = nil
        XCTAssertTrue(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: capture))
        try fixture.owner.mutate { workspace in
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
            workspace.spaces[0].tabs = [tab]
            workspace.spaces[0].selectedTabID = tab.id
        }
        XCTAssertNil(root.resolve(try emptyEvent(frame), state: state))
    }

    func testEmptySearchRejectsNonemptyPagesOverlaysAndInvalidPresentation() throws {
        let fixture = try ToolbarFixture.empty()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let prompt = Root.EmptySearch(title: "Search or enter a URL", width: 400)
        func denied(_ data: Data) -> Bool { XCTFail("Ineligible prompt delivered"); return false }
        let plain = Root(owner: fixture.owner, window: fixture.window)
        XCTAssertFalse(plain.present(state, find: nil, bar: nil, emptySearch: prompt, send: denied))
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: fixture.owner, editCurrent: false))
        XCTAssertFalse(root.present(state, find: nil, bar: bar, emptySearch: prompt, send: denied))
        XCTAssertFalse(root.present(state, find: find(1), bar: nil, emptySearch: prompt, send: denied))
        for invalid in [
            Root.EmptySearch(title: " ", width: 400), Root.EmptySearch(title: "X\0", width: 400),
            Root.EmptySearch(title: prompt.title, width: 32), Root.EmptySearch(title: prompt.title, width: 65536),
        ] {
            XCTAssertFalse(root.present(state, find: nil, bar: nil, emptySearch: invalid, send: denied))
        }
        fixture.selection.nativePage = UUID()
        XCTAssertFalse(root.present(state, find: nil, bar: nil, emptySearch: prompt, send: denied))
        let live = try ToolbarFixture()
        let active = Root(owner: live.owner, window: live.window) { live.selection }
        XCTAssertFalse(active.present(try self.state(live), find: nil, bar: nil, emptySearch: prompt, send: denied))
    }
}

extension DesktopWindowToolbarTests {
    private func drain(
        _ root: Root, _ batch: Root.FindBatch, state: DesktopSidebarState,
        current: () -> (Bool, Bool)
    ) -> [Root.FindOwner.Effect] {
        var effects: [Root.FindOwner.Effect] = []
        root.drainFindBatch(batch, state: state, current: current) {
            effects.append($0); return true
        }
        return effects
    }

    private func withBatch(
        toolbarRead: @escaping () -> Void = {},
        _ check: (Root, Root.FindOwner, DesktopSidebarState, Root.FindBatch, ToolbarFixture) throws -> Void
    ) throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) {
            toolbarRead(); return fixture.selection
        }
        let find = Root.FindOwner(host: .windows)
        let snapshot = Root.Find(
            document: 1, generation: 1, queryRevision: 1, count: "", spokenCount: "",
            previous: true, next: true, close: true, replacement: "")
        XCTAssertTrue(root.present(state, find: snapshot, bar: nil) { _ in true })
        XCTAssertNotNil(find.bind(root.root, generation: 1, revision: 1, on: 1))
        XCTAssertNil(root.beginFindBatch(find, document: 2))
        let batch = try XCTUnwrap(root.beginFindBatch(find, document: 1))
        XCTAssertNil(root.beginFindBatch(find, document: 1))
        try check(root, find, state, batch, fixture)
        XCTAssertFalse(batch.append(Data()))
        XCTAssertTrue(
            drain(root, batch, state: state) {
                XCTFail(); return (true, false)
            }.isEmpty)
    }

    private func envelope(_ state: DesktopSidebarState, _ payload: String, kind: String = "find", revision: Int = 1)
        throws -> Data
    {
        try JSONSerialization.data(
            withJSONObject: [
                "window": state.windowID.uuidString, "space": state.spaceID.uuidString, "version": 1,
                "revision": revision, "kind": kind, "payload": payload,
            ], options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private var advance: String { #"{"generation":1,"query_revision":2,"action":"find.next"}"# }
    private var editQuery: String { #"{"generation":1,"query_revision":2,"edit":"seed"}"# }

    func testBatchDrainsFailuresBeforeNavigation() throws {
        try withBatch { root, find, state, batch, _ in
            XCTAssertFalse(batch.append(try envelope(state, self.advance, kind: "toolbar")))
            XCTAssertFalse(batch.append(try envelope(state, self.advance, revision: 2)))
            for payload in [
                self.editQuery, self.advance, #"{"generation":1,"query_revision":3,"error":"edit-undelivered"}"#,
            ] {
                XCTAssertTrue(batch.append(try envelope(state, payload)))
            }
            let effects = drain(root, batch, state: state) { (true, false) }
            guard effects.count == 2, case .search(1, _, "seed", true, false) = effects[0], case .stop(1) = effects[1]
            else { return XCTFail() }
            XCTAssertFalse(find.canNavigate)
            XCTAssertEqual(find.revision, 3)
        }
    }

    func testBatchWrongWindowDoesNotConsumeAndCloseDropsNavigation() throws {
        try withBatch { root, find, state, batch, _ in
            for payload in [self.editQuery, self.advance, #"{"generation":1,"action":"find.close"}"#, self.advance] {
                XCTAssertTrue(batch.append(try envelope(state, payload)))
            }
            let sibling = DesktopSidebarState(windowID: UUID(), spaceID: state.spaceID)
            XCTAssertTrue(
                drain(root, batch, state: sibling) {
                    XCTFail(); return (true, false)
                }.isEmpty)
            let effects = drain(root, batch, state: state) { (true, false) }
            guard effects.count == 3, case .search(1, _, "seed", true, false) = effects[0],
                case .stop(1) = effects[1], case .focusPage(1) = effects[2]
            else { return XCTFail() }
            XCTAssertNil(find.session.presentation)
        }
    }

    func testBatchRechecksCompositionAndOwnership() throws {
        for replace in [false, true] {
            try withBatch { root, find, state, batch, _ in
                XCTAssertTrue(batch.append(try envelope(state, self.editQuery)))
                XCTAssertTrue(batch.append(try envelope(state, self.advance)))
                var reads = 0
                let effects = drain(root, batch, state: state) {
                    reads += 1
                    XCTAssertFalse(root.clear { _ in true })
                    if reads == 2 && replace {
                        _ = find.retire()
                        XCTAssertNotNil(find.bind(root.root, generation: 2, revision: 1, on: 1))
                    }
                    return (true, reads == 2 && !replace)
                }
                XCTAssertEqual(reads, 2)
                XCTAssertEqual(effects.count, 1)
                XCTAssertTrue(find.owns(root.root, generation: replace ? 2 : 1, on: 1))
            }
        }
    }

    func testBatchSearchRejectionPrecedesDependentNavigation() throws {
        for rejected in 0...1 {
            try withBatch { root, _, state, batch, _ in
                for payload in [self.editQuery, self.advance, self.advance] {
                    XCTAssertTrue(batch.append(try envelope(state, payload)))
                }
                var continuations: [Bool] = []
                root.drainFindBatch(batch, state: state, current: { (true, false) }) { effect in
                    guard case .search(1, _, "seed", true, let next) = effect else { XCTFail(); return false }
                    continuations.append(next)
                    return continuations.count != rejected + 1
                }
                XCTAssertEqual(continuations, rejected == 0 ? [false, false, true] : [false, true, false])
            }
        }
    }

    func testBatchReplacementDuringSearchOrStopPreventsNavigationOrFocus() throws {
        for close in [false, true] {
            try withBatch { root, find, state, batch, _ in
                let first = close ? #"{"generation":1,"action":"find.close"}"# : self.editQuery
                XCTAssertTrue(batch.append(try envelope(state, first)))
                XCTAssertTrue(batch.append(try envelope(state, self.advance)))
                var count = 0
                root.drainFindBatch(batch, state: state, current: { (true, false) }) { _ in
                    count += 1
                    XCTAssertFalse(root.clear { _ in true })
                    XCTAssertTrue(
                        self.drain(root, batch, state: state) {
                            XCTFail(); return (true, false)
                        }.isEmpty)
                    _ = find.retire()
                    XCTAssertNotNil(find.bind(root.root, generation: 2, revision: 1, on: 1))
                    return true
                }
                XCTAssertEqual(count, 1)
                XCTAssertTrue(find.owns(root.root, generation: 2, on: 1))
            }
        }
    }

    func testBatchObservesCompositionStartedByToolbarRead() throws {
        var reads: Int?
        try withBatch(toolbarRead: { if let count = reads { reads = count + 1 } }) { root, _, state, batch, _ in
            XCTAssertTrue(batch.append(try envelope(state, self.editQuery)))
            XCTAssertTrue(batch.append(try envelope(state, self.advance)))
            reads = 0
            let effects = drain(root, batch, state: state) { (true, reads == 2) }
            XCTAssertEqual(reads, 2)
            XCTAssertEqual(effects.count, 1)
        }
    }

    func testBatchOverflowRetiresOnlyMatchingField() throws {
        for large in [false, true] {
            try withBatch { root, find, state, batch, _ in
                let input = try envelope(state, large ? String(repeating: "x", count: 525000) : self.advance)
                for _ in 0..<(large ? 1 : 64) { XCTAssertTrue(batch.append(input)) }
                XCTAssertFalse(batch.append(input))
                let refresh = Root.Find(
                    document: 1, generation: 1, queryRevision: 1, count: "", spokenCount: "",
                    previous: true, next: true, close: true, replacement: nil)
                XCTAssertFalse(
                    root.present(state, find: refresh, bar: nil) { _ in
                        XCTFail(); return true
                    })
                let effects = drain(root, batch, state: state) { (true, false) }
                guard effects.count == 1, case .stop(1) = effects.first else { return XCTFail() }
                XCTAssertNil(find.session.presentation)
                XCTAssertNil(root.beginFindBatch(find, document: 1))
            }
        }
        try withBatch { root, find, state, batch, _ in
            XCTAssertTrue(batch.append(try envelope(state, self.editQuery)))
            XCTAssertTrue(root.clear { _ in true })
            _ = find.retire()
            XCTAssertNotNil(find.bind(root.root, generation: 2, revision: 1, on: 1))
            XCTAssertTrue(
                drain(root, batch, state: state) {
                    XCTFail(); return (true, false)
                }.isEmpty)
            XCTAssertTrue(find.owns(root.root, generation: 2, on: 1))
        }
    }
}

extension DesktopWindowToolbarTests {
    private func footerEvent(_ frame: Data, _ verb: String) throws -> Data {
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        let content = try XCTUnwrap(outer["content"] as? [String: Any])
        let window = try XCTUnwrap(outer["window"] as? String)
        let space = try XCTUnwrap(content["space"] as? String)
        let token = try XCTUnwrap(content["sidebar_token"] as? String)
        let revision = try XCTUnwrap(outer["revision"] as? UInt64)
        return try JSONSerialization.data(
            withJSONObject: [
                "version": 1, "window": window, "space": space, "revision": revision,
                "kind": "footer", "payload": "1|\(window)|\(space)|\(token)|\(verb)",
            ], options: .sortedKeys)
    }

    func testFooterProposalsRequireTheCurrentFittingRegularWindow() throws {
        for host in [DesktopDynamicPreview.Host.mac, .windows] {
            let fixture = try ToolbarFixture()
            try fixture.owner.mutate {
                $0.spaces[0].name = "Same"
                $0.spaces[0].symbol = "house.fill"
                let profile = $0.spaces[0].profileID
                for _ in 0..<(host == .mac ? 4 : 5) {
                    $0.spaces.append(AvenSpace(name: "Same", symbol: "house.fill", profileID: profile))
                }
                $0.sidebarPosition = .right
            }
            let state = try state(fixture)
            let model = try XCTUnwrap(fixture.owner.snapshot)
            let ids = model.spaces.map(\.id)
            let icon = "\u{F10A}"
            func ticket(_ fitting: [UUID], width: Int = 320) -> Root.Footer {
                Root.Footer(
                    window: fixture.window, space: state.spaceID, host: host, width: width,
                    fitting: fitting, catalog: ["house.fill": icon])
            }
            let footer = ticket(ids)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            var frame = Data()
            func show(_ source: Root.Footer) -> Bool {
                root.present(state, find: nil, bar: nil, headingIcon: icon, footer: source) {
                    frame = $0
                    return true
                }
            }
            XCTAssertFalse(show(ticket([ids[0]])))
            XCTAssertFalse(show(ticket(Array(ids.reversed()))))
            let minimum = host == .mac ? 292 : 288
            XCTAssertFalse(show(ticket(ids, width: minimum - 1)))
            XCTAssertTrue(show(ticket(ids, width: minimum)))
            XCTAssertFalse(
                root.present(state, find: nil, bar: nil, headingIcon: "\u{F04D}", footer: footer) { _ in
                    XCTFail("Wrong heading glyph")
                    return true
                })
            XCTAssertTrue(show(footer))
            let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
            let body = try XCTUnwrap(outer["content"] as? [String: Any])
            let wire = try XCTUnwrap(body["footer"] as? [String: Any])
            let spaces = try XCTUnwrap(wire["spaces"] as? [[String: String]])
            XCTAssertEqual(spaces.map { $0["id"] }, ids.map { $0.uuidString })
            XCTAssertEqual(wire["right"] as? Bool, true)
            let stale = try footerEvent(frame, "create")
            let download = host == .mac ? "libraryDownloads" : "downloads"
            let choices: [(String, Root.FooterProposal?)] = [
                (download, host == .mac ? .libraryDownloads : .downloads),
                ("select|\(ids[1])", .select(ids[1])), ("create", .create), ("newTab", nil),
                ("select|\(UUID())", nil), (host == .mac ? "downloads" : "libraryDownloads", nil),
            ]
            for (verb, expected) in choices {
                XCTAssertTrue(show(footer))
                XCTAssertNil(root.resolveFooter(stale, state: state, current: footer))
                let click = try footerEvent(frame, verb)
                XCTAssertEqual(root.resolveFooter(click, state: state, current: footer), expected)
                XCTAssertNil(root.resolveFooter(try footerEvent(frame, "create"), state: state, current: footer))
            }
            XCTAssertTrue(show(footer))
            let click = try footerEvent(frame, "create")
            XCTAssertNil(root.resolveFooter(click, state: state, current: ticket(ids)))
            XCTAssertNil(root.resolveFooter(click, state: state, current: footer))
            XCTAssertEqual(fixture.owner.snapshot, model)
            XCTAssertTrue(show(footer))
            let old = try footerEvent(frame, "select|\(ids[1])")
            try fixture.owner.mutate { $0.spaces.swapAt(0, 1) }
            XCTAssertNil(root.resolveFooter(old, state: state, current: footer))
            XCTAssertFalse(show(footer))
        }
    }

    func testFooterRevalidatesDuringToolbarReadsDeliveryAndDispatch() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let symbol = try XCTUnwrap(fixture.owner.snapshot?.spaces.first?.symbol)
        let icon = "\u{F10A}"
        func ticket() -> Root.Footer {
            Root.Footer(
                window: fixture.window, space: state.spaceID, host: .mac, width: 320,
                fitting: [state.spaceID], catalog: [symbol: icon])
        }
        var revoke: Root.Footer?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            revoke?.retire()
            return fixture.selection
        }
        var frame = Data()
        let first = ticket()
        revoke = first
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, footer: first) { _ in
                XCTFail("Retired before send")
                return true
            })
        revoke = nil
        let second = ticket()
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil, headingIcon: icon, footer: second) {
                frame = $0
                second.retire()
                return true
            })
        XCTAssertNil(root.resolveFooter(try footerEvent(frame, "create"), state: state, current: second))
        for stage in 0..<3 {
            let source = ticket()
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, headingIcon: icon, footer: source) {
                    frame = $0
                    return true
                })
            let selection = fixture.selection
            if stage == 0 { revoke = source }
            if stage == 1 { fixture.selection.generation = UUID() }
            if stage == 2 { _ = root.resolve(try event(frame, "back"), state: state) }
            let click = try footerEvent(frame, "create")
            XCTAssertNil(root.resolveFooter(click, state: state, current: source))
            revoke = nil
            fixture.selection = selection
            XCTAssertNil(root.resolveFooter(click, state: state, current: source))
        }
    }
}

extension DesktopWindowToolbarTests {
    func testArchiveDrawerRequiresTheCurrentPageAndEditorAndConsumesEachProposal() throws {
        for host in [DesktopArchiveSearch.Host.mac, .windows] {
            let fixture = try ToolbarFixture()
            let state = try state(fixture)
            let profile = AvenProfile(name: "Second")
            let url = try XCTUnwrap(URL(string: "https://archive.invalid/private-path"))
            var tab = AvenTab(url: url, title: "Report")
            tab.profileID = profile.id
            let record = ArchivedTab(tab: tab, spaceID: state.spaceID, profileID: profile.id)
            try fixture.owner.mutate {
                $0.profiles.append(profile)
                $0.archivedTabs = [record]
            }
            let original = fixture.owner.revision
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            var frame = Data()
            func show(_ drawer: DesktopWindowArchive?) -> Bool {
                root.present(state, find: find(1, seed: root.revision == 0), bar: nil, archive: drawer) {
                    frame = $0
                    return true
                }
            }
            func content() throws -> [String: Any] {
                let data = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
                return try XCTUnwrap(data["content"] as? [String: Any])
            }
            func hiddenClick() throws -> Data {
                let token = try XCTUnwrap(content()["sidebar_token"] as? String)
                return try envelope(
                    state, "1|\(fixture.window)|\(state.spaceID)|\(token)|new",
                    kind: "sidebar", revision: Int(root.revision))
            }
            XCTAssertNil(root.openArchive(state, host: host, width: 420))
            XCTAssertTrue(show(nil))
            XCTAssertNil(root.openArchive(state, host: host, width: 359))
            let drawer = try XCTUnwrap(root.openArchive(state, host: host, width: 420))
            XCTAssertNil(root.resolve(try hiddenClick(), state: state))
            XCTAssertTrue(show(drawer))
            XCTAssertNil(root.pageFocusTarget(state))
            XCTAssertNil(root.resolve(try hiddenClick(), state: state))
            XCTAssertNil(frame.range(of: Data("private-path".utf8)))
            XCTAssertNil(frame.range(of: Data(profile.id.uuidString.utf8)))
            func click(_ verb: String, on opening: DesktopWindowArchive) throws -> Data {
                try envelope(
                    state, "1|\(opening.opening)|\(opening.live.generation)|\(verb)",
                    kind: "archive", revision: Int(root.revision))
            }
            let archive = try XCTUnwrap(content()["archive"] as? [String: Any])
            let body = try XCTUnwrap(archive["body"] as? [String: Any])
            let session = try XCTUnwrap(body["session"] as? String)
            let restore = try click("restore|1|\(session)|1|\(record.id)", on: drawer)
            let expected = DesktopLibraryArchive.Restore(window: fixture.window, profile: profile.id, record: record.id)
            XCTAssertEqual(root.resolveDrawer(restore, state: state, current: drawer), .restore(expected))
            XCTAssertNil(root.resolveDrawer(restore, state: state, current: drawer))
            XCTAssertNil(root.resolveDrawer(try click("back", on: drawer), state: state, current: drawer))
            XCTAssertTrue(show(drawer))
            let back = try click("back", on: drawer)
            let action = DesktopArchiveSearch.Action(editor: drawer.editor, generation: 1, text: "absent", clear: false)
            drawer.live.text = action.text
            drawer.live.generation = 1
            drawer.live.focused = true
            XCTAssertTrue(
                root.editDrawer(drawer, state: state, revision: root.revision, opening: drawer.opening, action: action)
            )
            XCTAssertNil(root.resolveDrawer(back, state: state, current: drawer))
            XCTAssertTrue(show(drawer))
            XCTAssertNil(frame.range(of: Data("absent".utf8)))
            XCTAssertNil(frame.range(of: Data(record.id.uuidString.utf8)))
            XCTAssertNil(root.resolveDrawer(back, state: state, current: drawer))
            let dismiss = try click("back", on: drawer)
            XCTAssertEqual(root.resolveDrawer(dismiss, state: state, current: drawer), .back)
            XCTAssertNil(root.resolveDrawer(dismiss, state: state, current: drawer))
            XCTAssertTrue(show(nil))
            let fresh = try XCTUnwrap(root.openArchive(state, host: host, width: 420))
            XCTAssertNotEqual(fresh.opening, drawer.opening)
            XCTAssertTrue(show(fresh))
            XCTAssertFalse(show(drawer))
            XCTAssertNil(root.resolveDrawer(try click("back", on: drawer), state: state, current: fresh))
            XCTAssertEqual(
                root.resolveDrawer(try click("archived", on: fresh), state: state, current: fresh), .archived)
            XCTAssertTrue(show(fresh))
            let selection = fixture.selection
            fixture.selection.generation = UUID()
            let late = try click("back", on: fresh)
            XCTAssertNil(root.resolveDrawer(late, state: state, current: fresh))
            fixture.selection = selection
            XCTAssertNil(root.resolveDrawer(late, state: state, current: fresh))
            XCTAssertEqual(fixture.owner.revision, original)
        }
    }

    func testRetainedArchiveDrawerLosesDraftAndResultsWhenWindowDrops() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let drawer: DesktopWindowArchive
        do {
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
            drawer = try XCTUnwrap(root.openArchive(state, host: .mac, width: 420))
            XCTAssertTrue(root.present(state, find: nil, bar: nil, archive: drawer) { _ in true })
            drawer.live.focused = true
            drawer.live.generation = 1
            drawer.live.text = "draft"
            let edit = DesktopArchiveSearch.Action(editor: drawer.editor, generation: 1, text: "draft", clear: false)
            XCTAssertTrue(
                root.editDrawer(drawer, state: state, revision: root.revision, opening: drawer.opening, action: edit))
            XCTAssertTrue(root.present(state, find: nil, bar: nil, archive: drawer) { _ in true })
            withExtendedLifetime(root) { XCTAssertEqual(drawer.live.text, "draft") }
        }
        XCTAssertTrue(drawer.live.text.isEmpty)
        drawer.live.text = "draft"
        XCTAssertNil(drawer.frame(revision: 4))
    }

    func testArchiveDrawerRejectsConflictingContentAndReentrantWithdrawal() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        var withdraw: DesktopWindowArchive?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            withdraw?.retire()
            return fixture.selection
        }
        for stage in 0..<5 {
            XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
            let drawer = try XCTUnwrap(root.openArchive(state, host: .windows, width: 420))
            if stage == 0 { withdraw = drawer }
            XCTAssertFalse(
                root.present(
                    state, find: nil, bar: nil, headingIcon: stage == 1 ? "\u{F04D}" : nil,
                    archive: drawer
                ) { _ in
                    XCTAssertGreaterThan(stage, 1)
                    if stage == 2 {
                        drawer.retire()
                    } else if stage == 3 {
                        drawer.live.marked = true
                    } else {
                        do { try fixture.owner.mutate { $0.spaces[0].name = "Changed during send" } } catch {
                            XCTFail("Mutation failed")
                        }
                    }
                    return true
                })
            XCTAssertFalse(
                root.present(state, find: nil, bar: nil, archive: drawer) { _ in
                    XCTFail(); return true
                })
            withdraw = nil
        }
    }
}

extension DesktopWindowToolbarTests {
    private func downloadItem(_ profile: UUID) -> DesktopDownloadRows.Item {
        let record = DownloadRecord(
            id: "private-record", profile: profile, name: "Example.txt", path: "/hidden/example",
            source: "https://hidden.invalid/source", mime: "", state: .running,
            started: Date(timeIntervalSince1970: 100))
        return .init(
            record: record, generation: UUID(), fileType: "Document", windowsPercent: 10, externallyRemoved: false,
            capabilities: .init(filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: 4))
    }

    func testDownloadsRetainOnlyCurrentProfileResultsAndConsumeOneGrant() throws {
        for host in [DesktopArchiveSearch.Host.mac, .windows] {
            let fixture = try ToolbarFixture()
            let state = try state(fixture)
            try fixture.owner.mutate { $0.profiles.append(AvenProfile(name: "Other private profile")) }
            let initial = fixture.owner.revision
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            var bytes = Data()
            func show(_ current: DesktopWindowDownloads?) -> Bool {
                root.present(state, find: find(1, seed: root.revision == 0), bar: nil, downloads: current) {
                    bytes = $0
                    return true
                }
            }
            XCTAssertNil(root.openDownloads(state, host: host, width: 420))
            XCTAssertTrue(show(nil))
            XCTAssertNil(root.openDownloads(state, host: host, width: 481))
            var filter = DownloadFilter()
            filter.profile = UUID()
            XCTAssertNil(root.openDownloads(state, host: host, width: 420, filter: filter))
            filter.profile = nil
            filter.state = .running
            let drawer = try XCTUnwrap(root.openDownloads(state, host: host, width: 420, filter: filter))
            XCTAssertNil(root.openArchive(state, host: host, width: 420))
            XCTAssertNil(root.pageFocusTarget(state))
            let first = try XCTUnwrap(drawer.request)
            let item = downloadItem(first.profile)
            XCTAssertTrue(drawer.supply([item], for: first))
            XCTAssertFalse(drawer.supply([], for: first))
            XCTAssertTrue(show(drawer))
            func body(_ revision: Int, _ lifetime: Int) throws -> [String: Any] {
                let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                let content = try XCTUnwrap(frame["content"] as? [String: Any])
                XCTAssertNotNil(content["find"])
                XCTAssertNil(content["archive"])
                let downloads = try XCTUnwrap(content["downloads"] as? [String: Any])
                XCTAssertEqual(downloads["revision"] as? Int, revision)
                XCTAssertEqual(downloads["lifetime"] as? Int, lifetime)
                XCTAssertEqual(downloads["generation"] as? UInt64, drawer.live.generation)
                for hidden in [
                    "hidden.invalid", "hidden/example", "private-record", "Other private profile", "absent",
                    item.generation.uuidString,
                ] {
                    XCTAssertNil(bytes.range(of: Data(hidden.utf8)))
                }
                return try XCTUnwrap(downloads["body"] as? [String: Any])
            }
            func click(_ verb: String, kind: String = "downloads") throws -> Data {
                try envelope(
                    state, "1|\(drawer.opening)|\(drawer.live.generation)|\(verb)", kind: kind,
                    revision: Int(root.revision))
            }
            let start = try body(1, 1)
            let token = try XCTUnwrap(start["token"] as? String)
            let id = try XCTUnwrap((start["rows"] as? [[String: Any]])?.first?["id"] as? String)
            let prefix = "action|1|\(fixture.window)|\(token)|"
            let pause = try click(prefix + id + "|menu.pause")
            XCTAssertNil(root.resolveDrawer(try click("back", kind: "archive"), state: state, current: drawer))
            guard case .row(let target) = root.resolveDrawer(pause, state: state, current: drawer) else {
                return XCTFail("Expected a scoped Pause proposal")
            }
            XCTAssertEqual(
                target,
                .init(
                    scope: drawer.live.scope, record: item.record.id, generation: item.generation,
                    action: .pause, menu: true))
            XCTAssertNil(root.resolveDrawer(pause, state: state, current: drawer))
            XCTAssertNil(root.resolveDrawer(try click(prefix + "filter|reset"), state: state, current: drawer))

            XCTAssertTrue(show(drawer))
            let second = try body(2, 1)
            XCTAssertNotEqual(second["token"] as? String, token)
            XCTAssertEqual((second["rows"] as? [[String: Any]])?.first?["id"] as? String, id)
            let back = try click("back")
            let secondToken = try XCTUnwrap(second["token"] as? String)
            let secondPrefix = "action|1|\(fixture.window)|\(secondToken)|"
            let oldPause = try click(secondPrefix + id + "|menu.pause")
            let oldReset = try click(secondPrefix + "filter|reset")
            XCTAssertTrue(drawer.supply([item], for: try XCTUnwrap(drawer.request)))
            XCTAssertNil(root.resolveDrawer(oldPause, state: state, current: drawer))
            XCTAssertNil(root.resolveDrawer(oldReset, state: state, current: drawer))
            XCTAssertNil(root.resolveDrawer(try click("downloads"), state: state, current: drawer))
            let pending = try XCTUnwrap(drawer.request)
            drawer.live.focused = true
            drawer.live.generation = 1
            drawer.live.text = "absent"
            let action = DesktopArchiveSearch.Action(editor: drawer.editor, generation: 1, text: "absent", clear: false)
            XCTAssertTrue(
                root.editDrawer(drawer, state: state, revision: root.revision, opening: drawer.opening, action: action))
            XCTAssertFalse(
                root.editDrawer(drawer, state: state, revision: root.revision, opening: drawer.opening, action: action))
            XCTAssertNil(root.resolveDrawer(back, state: state, current: drawer))
            // The newly committed query has no published Back control yet.
            XCTAssertNil(root.resolveDrawer(try click("back"), state: state, current: drawer))
            XCTAssertFalse(drawer.supply([item], for: pending))
            let edited = try XCTUnwrap(drawer.request)
            XCTAssertEqual(edited.value.query, "absent")
            XCTAssertTrue(drawer.supply([], for: edited))
            XCTAssertTrue(show(drawer))
            let empty = try body(3, 2)
            XCTAssertEqual(empty["empty"] as? String, "matches")
            let emptyToken = try XCTUnwrap(empty["token"] as? String)
            let reset = try click("action|1|\(fixture.window)|\(emptyToken)|filter|reset")
            guard case .filter(let proposal) = root.resolveDrawer(reset, state: state, current: drawer) else {
                return XCTFail("Expected reset")
            }
            XCTAssertEqual(proposal.revision, edited.revision)
            XCTAssertEqual(proposal.value.query, "absent")
            XCTAssertNil(proposal.value.state)
            XCTAssertNil(root.resolveDrawer(reset, state: state, current: drawer))
            let resetRequest = try XCTUnwrap(drawer.request)
            XCTAssertNotEqual(resetRequest.revision, edited.revision)
            XCTAssertTrue(drawer.supply([], for: resetRequest))
            XCTAssertTrue(show(drawer))
            _ = try body(4, 3)
            guard case .back = root.resolveDrawer(try click("back"), state: state, current: drawer) else {
                return XCTFail("Expected back")
            }
            XCTAssertNil(drawer.request)
            XCTAssertEqual(drawer.live.text, "")
            XCTAssertNil(root.openArchive(state, host: host, width: 420))
            XCTAssertTrue(show(nil))
            let archive = try XCTUnwrap(root.openArchive(state, host: host, width: 420))
            XCTAssertNil(root.openDownloads(state, host: host, width: 420))
            XCTAssertFalse(root.present(state, find: nil, bar: nil, archive: archive, downloads: drawer) { _ in true })
            XCTAssertFalse(show(drawer))
            XCTAssertEqual(fixture.owner.revision, initial)
        }
    }

    func testDownloadsQueuedBackSurvivesProgressOnlyForCurrentEditor() throws {
        for host in [DesktopArchiveSearch.Host.mac, .windows] {
            for marked in [false, true] {
                let fixture = try ToolbarFixture()
                let state = try state(fixture)
                let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
                XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
                let drawer = try XCTUnwrap(root.openDownloads(state, host: host, width: 420))
                let first = try XCTUnwrap(drawer.request)
                var item = downloadItem(first.profile)
                XCTAssertTrue(drawer.supply([item], for: first))
                XCTAssertTrue(root.present(state, find: nil, bar: nil, downloads: drawer) { _ in true })
                let back = try envelope(
                    state, "1|\(drawer.opening)|0|back", kind: "downloads", revision: Int(root.revision))
                let progress = try XCTUnwrap(drawer.request)
                item.windowsPercent = 25
                XCTAssertTrue(drawer.supply([item], for: progress))
                drawer.live.marked = marked
                let result = root.resolveDrawer(back, state: state, current: drawer)
                if marked {
                    XCTAssertNil(result)
                } else {
                    guard case .back = result else { return XCTFail("Expected queued Back after progress") }
                }
                XCTAssertTrue(drawer.retired)
                XCTAssertNil(root.resolveDrawer(back, state: state, current: drawer))
                XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
            }
        }
    }

    func testDownloadsRejectStaleEvidenceWithdrawalAndHiddenInput() throws {
        for host in [DesktopArchiveSearch.Host.mac, .windows] {
            for stage in 0...6 {
                let fixture = try ToolbarFixture()
                let state = try state(fixture)
                let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
                XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
                let drawer = try XCTUnwrap(root.openDownloads(state, host: host, width: 420))
                let request = try XCTUnwrap(drawer.request)
                if stage != 0 {
                    let item = downloadItem(stage == 1 ? UUID() : request.profile)
                    XCTAssertEqual(drawer.supply([item], for: request), stage != 1)
                }
                let sent = root.present(state, find: nil, bar: nil, downloads: drawer) { _ in
                    XCTAssertGreaterThan(stage, 1)
                    if stage == 2 { drawer.retire() }
                    if stage == 3 {
                        guard let changed = drawer.request else { return false }
                        XCTAssertTrue(drawer.supply([], for: changed))
                    }
                    if stage == 4 { drawer.live.marked = true }
                    return true
                }
                XCTAssertEqual(sent, stage > 4)
                if stage == 5 {
                    try reload(fixture)
                    let event = try envelope(
                        state, "1|\(drawer.opening)|0|back", kind: "downloads",
                        revision: Int(root.revision))
                    XCTAssertNil(root.resolveDrawer(event, state: state, current: drawer))
                } else if stage == 6 {
                    drawer.live.text = "marked"
                    drawer.live.focused = true
                    drawer.live.marked = true
                    drawer.live.generation = 1
                    XCTAssertFalse(
                        root.editDrawer(
                            drawer, state: state, revision: root.revision, opening: drawer.opening,
                            action: .init(editor: drawer.editor, generation: 1, text: "marked", clear: false)))
                }
                XCTAssertTrue(drawer.retired)
                XCTAssertNil(drawer.request)
                XCTAssertTrue(drawer.live.text.isEmpty)
                XCTAssertFalse(drawer.supply([], for: request))
            }
        }
    }
}

extension DesktopWindowToolbarTests {
    func testDownloadRequestsCannotSurviveClearOrAccessTurnover() throws {
        for host in [DesktopArchiveSearch.Host.mac, .windows] {
            let fixture = try ToolbarFixture()
            let state = try state(fixture)
            let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
            XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
            let drawer = try XCTUnwrap(root.openDownloads(state, host: host, width: 360))
            let original = try XCTUnwrap(drawer.request)
            XCTAssertTrue(drawer.supply([], for: original))
            XCTAssertTrue(root.present(state, find: nil, bar: nil, downloads: drawer) { _ in true })
            let stale = try XCTUnwrap(drawer.request)
            drawer.live.focused = true
            drawer.live.text = "draft"
            drawer.live.generation = 1
            XCTAssertTrue(
                root.editDrawer(
                    drawer, state: state, revision: root.revision, opening: drawer.opening,
                    action: .init(editor: drawer.editor, generation: 1, text: "draft", clear: false)))
            let draft = try XCTUnwrap(drawer.request)
            drawer.live.focused = false
            XCTAssertTrue(
                root.editDrawer(
                    drawer, state: state, revision: root.revision, opening: drawer.opening,
                    action: .init(editor: drawer.editor, generation: 2, text: "", clear: true)))
            drawer.live.text = ""
            drawer.live.generation = 2
            let cleared = try XCTUnwrap(drawer.request)
            XCTAssertEqual(cleared.value, stale.value)
            XCTAssertNotEqual(cleared.revision, stale.revision)
            XCTAssertFalse(drawer.supply([], for: stale))
            XCTAssertFalse(drawer.supply([], for: draft))
            XCTAssertTrue(drawer.supply([], for: cleared))
            XCTAssertTrue(root.present(state, find: nil, bar: nil, downloads: drawer) { _ in true })
            let event = try envelope(
                state, "1|\(drawer.opening)|2|downloads", kind: "downloads", revision: Int(root.revision))
            let late = try XCTUnwrap(drawer.request)
            fixture.owner.protectedAccessChanged()
            XCTAssertFalse(drawer.supply([], for: late))
            XCTAssertNil(root.resolveDrawer(event, state: state, current: drawer))
            XCTAssertTrue(drawer.retired)
        }
    }
}
