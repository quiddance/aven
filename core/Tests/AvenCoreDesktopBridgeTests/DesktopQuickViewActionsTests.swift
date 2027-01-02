import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopQuickViewActionsTests: XCTestCase {
    private typealias Actions = DesktopQuickViewActions
    private let window = UUID(), store = UUID(), page = UUID(), preview = UUID()
    private let sessions = AuxiliarySessions<ObjectIdentifier>()
    private let url = URL(string: "https://preview.invalid/hidden")!

    private func model() -> Workspace {
        var workspace = Workspace()
        let tab = AvenTab(url: url)
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        return workspace
    }

    private func mac(_ model: Workspace) -> Actions.Source {
        let space = model.spaces[0]
        let source = space.tabs[0].id
        XCTAssertTrue(sessions.register(preview, kind: .quickView(source: source)))
        return .init(
            workspace: .init(
                scope: .init(window: window, space: space.id, generation: UUID()), admitted: true,
                availability: .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id)))),
            preview: preview, page: page, source: source, profile: space.profileID, url: url,
            document: UUID(), interactive: true,
            host: .macOS(
                lifecycle: sessions, networkSpace: space.id, visible: space.visibleTabIDs,
                shortcut: "Esc", escape: true, highlighted: false))
    }

    private func macActions(_ source: Actions.Source) -> Actions {
        Actions(scope: source.workspace.scope, macSource: store, preview: preview, page: page)
    }

    private func event(_ owner: Actions, _ name: String) -> Data {
        Data("1|\(owner.session.uuidString)|\(owner.revision)|\(name)".utf8)
    }

    private func check(
        _ owner: Actions, _ source: Actions.Source, style: String = "mac",
        hint: String = "Close Quick View (Esc)", maximize: String = "enabled", split: Bool = true,
        highlighted: Bool = false
    ) throws {
        let frame = try XCTUnwrap(owner.present(source))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": owner.session.uuidString, "revision": 1, "style": style,
                "interactive": source.interactive, "closeHint": hint, "maximize": maximize,
                "split": split, "highlighted": highlighted,
            ])
    }

    func testMacActionsOnlyProposeOnce() throws {
        let source = mac(model())
        let cases: [(String, Actions.Effect)] = [
            ("close", .close(preview: preview, page: page)),
            ("maximize", .maximize(preview: preview, page: page, space: source.workspace.scope.space)),
            ("split", .split(preview: preview, page: page, source: source.source)),
        ]
        for (name, effect) in cases {
            let owner = macActions(source)
            try check(owner, source)
            for invalid in ["close|", "split\n", "maximize|0", "Close"] {
                XCTAssertNil(owner.resolve(event(owner, invalid), current: source))
            }
            XCTAssertNil(owner.resolve(event(macActions(source), name), current: source))
            XCTAssertEqual(owner.resolve(event(owner, name), current: source), effect)
            XCTAssertNil(owner.resolve(event(owner, "close"), current: source))
            XCTAssertNil(owner.present(source))
            XCTAssertEqual(sessions.quickViewID, preview)
            XCTAssertFalse(sessions.isClosing(preview))
        }
    }

    func testUnavailableDestinationAndNativeSplitVisibility() throws {
        var workspace = model()
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        var source = mac(workspace)
        source.profile = other.id
        let restricted = macActions(source)
        try check(restricted, source, maximize: "hidden", split: false)
        for name in ["maximize", "split"] {
            XCTAssertNil(restricted.resolve(event(restricted, name), current: source))
        }
        source.profile = workspace.spaces[0].profileID
        source.host = .macOS(
            lifecycle: sessions, networkSpace: workspace.selectedSpaceID, visible: [],
            shortcut: "Esc", escape: true, highlighted: true)
        let highlighted = macActions(source)
        try check(highlighted, source, hint: "Press Escape again to close Quick View", split: false, highlighted: true)
        XCTAssertNil(highlighted.resolve(event(highlighted, "split"), current: source))
        XCTAssertNotNil(highlighted.resolve(event(highlighted, "close"), current: source))
    }

    func testRechecksDocumentPresentationAndAccess() throws {
        let workspace = model()
        let source = mac(workspace)
        var opening = source
        opening.interactive = false
        let disabled = macActions(opening)
        try check(disabled, opening, split: false)
        for name in ["close", "split", "maximize"] {
            XCTAssertNil(disabled.resolve(event(disabled, name), current: opening))
        }
        let changes: [(inout Actions.Source) -> Void] = [
            { $0.page = UUID() }, { $0.preview = UUID() }, { $0.document = UUID() },
            { $0.source = UUID() }, { $0.interactive = false }, { $0.workspace.admitted = false },
            { $0.url = $0.url.appendingPathComponent("next") },
            {
                $0.workspace.availability = .macOS(
                    source: self.store, revision: 1, workspace: workspace,
                    isPrivate: false, accessible: [])
            },
        ]
        for change in changes {
            let owner = macActions(source)
            try check(owner, source)
            var stale = source
            change(&stale)
            XCTAssertNil(owner.resolve(event(owner, "split"), current: stale))
            XCTAssertNil(owner.resolve(event(owner, "close"), current: source))
        }
        let closed = macActions(source)
        try check(closed, source)
        sessions.suspendQuickView(preview)
        XCTAssertNil(closed.resolve(event(closed, "close"), current: source))
    }

    func testWindowsReselectsRetainedPreviewWithoutRegisteringItAgain() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = model()
        workspace.spaces[0].tabs.append(AvenTab(url: url))
        try JSONEncoder().encode(workspace).write(to: file)
        let desktop = try DesktopWorkspace(path: file.path)
        let space = workspace.spaces[0]
        let first = space.tabs[0].id, second = space.tabs[1].id
        func register(_ source: UUID) throws -> Actions.Source {
            let page = UUID()
            let preview = try XCTUnwrap(
                desktop.beginQuickView(source: source, page: page, profile: space.profileID, in: nil))
            let scope = Actions.Scope(window: desktop.primaryWindowID, space: space.id, generation: UUID())
            return .init(
                workspace: .init(scope: scope, admitted: true, availability: .windows),
                preview: preview, page: page, source: source, profile: space.profileID, url: url, document: UUID(),
                interactive: true, host: .windows(bound: true, ready: true))
        }
        func actions(_ source: Actions.Source) -> Actions {
            Actions(scope: source.workspace.scope, owner: desktop, preview: source.preview, page: source.page)
        }
        var a = try register(first)
        let original = actions(a)
        XCTAssertNotNil(original.present(a))
        try desktop.mutate { $0.spaces[0].selectedTabID = second }
        let b = try register(second)
        let other = actions(b)
        XCTAssertNotNil(other.present(b))
        XCTAssertNil(actions(a).present(a))
        try desktop.mutate { $0.spaces[0].selectedTabID = first }
        XCTAssertNil(other.resolve(event(other, "maximize"), current: b))
        XCTAssertNil(actions(b).present(b))
        XCTAssertNil(original.resolve(event(original, "close"), current: a))
        a.workspace.scope = .init(window: desktop.primaryWindowID, space: space.id, generation: UUID())
        let restored = actions(a)
        try check(restored, a, style: "windows", hint: "Close Quick View", split: false)
        XCTAssertEqual(
            restored.resolve(event(restored, "maximize"), current: a),
            .maximize(preview: a.preview, page: a.page, space: space.id))
    }

    func testWindowsUsesRegisteredPageAndFreshPromotionReadiness() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let desktop = try DesktopWorkspace(path: file.path)
        let space = workspace.spaces[0]
        let tab = space.tabs[0].id
        let id = try XCTUnwrap(desktop.beginQuickView(source: tab, page: page, profile: space.profileID, in: nil))
        let scope = Actions.Scope(window: desktop.primaryWindowID, space: space.id, generation: UUID())
        var source = Actions.Source(
            workspace: .init(scope: scope, admitted: true, availability: .windows),
            preview: id, page: page, source: tab, profile: space.profileID, url: url, document: UUID(),
            interactive: true, host: .windows(bound: true, ready: true))
        func open(_ state: String) throws -> Actions {
            let owner = Actions(scope: scope, owner: desktop, preview: id, page: page)
            try check(owner, source, style: "windows", hint: "Close Quick View", maximize: state, split: false)
            XCTAssertNil(owner.resolve(event(owner, "split"), current: source))
            return owner
        }
        var spoof = source
        spoof.page = UUID()
        let wrongPage = Actions(scope: scope, owner: desktop, preview: id, page: spoof.page)
        XCTAssertNil(wrongPage.present(spoof))
        let revision = desktop.revision
        let ready = try open("enabled")
        XCTAssertEqual(
            ready.resolve(event(ready, "maximize"), current: source),
            .maximize(preview: id, page: page, space: space.id))
        XCTAssertEqual(desktop.revision, revision)
        let stale = try open("enabled")
        source.host = .windows(bound: true, ready: false)
        XCTAssertNil(stale.resolve(event(stale, "maximize"), current: source))
        let disabled = try open("disabled")
        XCTAssertNil(disabled.resolve(event(disabled, "maximize"), current: source))
        XCTAssertEqual(disabled.resolve(event(disabled, "close"), current: source), .close(preview: id, page: page))
        source.host = .windows(bound: false, ready: false)
        let closing = try open("hidden")
        let replaced = try open("hidden")
        let request = try XCTUnwrap(desktop.requestQuickViewClose(id: id, page: page, in: nil))
        XCTAssertNil(closing.resolve(event(closing, "close"), current: source))
        XCTAssertTrue(desktop.finishQuickViewClose(id: id, page: page, request: request, closed: true, in: nil))
        XCTAssertNotNil(desktop.beginQuickView(source: tab, page: UUID(), profile: space.profileID, in: nil))
        XCTAssertNil(replaced.resolve(event(replaced, "close"), current: source))
    }
}
