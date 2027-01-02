import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabIconTests: XCTestCase {
    private typealias Menu = DesktopTabMenu
    private let window = UUID(), store = UUID(), tab = UUID()

    private func workspace(icon: String?) -> Workspace {
        var model = Workspace()
        let page = URL(string: "https://example.invalid/private")!
        let selected = AvenTab(url: page)
        var background = AvenTab(id: tab, url: page, title: "Private title")
        background.icon = icon
        model.spaces[0].tabs = [selected, background]
        model.spaces[0].selectedTabID = selected.id
        return model
    }

    private func mac(_ model: Workspace, generation: UUID = UUID()) -> Menu.Source {
        .init(
            workspace: .init(
                scope: .init(window: window, space: model.selectedSpaceID, generation: generation), admitted: true,
                availability: .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id)))),
            host: .macOS(showWindow: true, editing: true))
    }

    private func request(_ source: Menu.Source, owner: DesktopWorkspace? = nil) throws -> Menu {
        let scope = source.workspace.scope
        let menu =
            owner.map { Menu(scope: scope, owner: $0, tab: tab) }
            ?? Menu(scope: scope, macSource: store, tab: tab)
        XCTAssertNotNil(menu.present(source))
        XCTAssertNil(menu.takeIcon(source))
        let bytes = Data("1|\(menu.session)|1|icon".utf8)
        XCTAssertEqual(menu.resolve(bytes, current: source), .icon(space: scope.space, tab: tab))
        XCTAssertNil(menu.resolve(bytes, current: source))
        XCTAssertNil(menu.takeRename(source))
        return menu
    }

    private func action(_ editor: DesktopTabIcon, _ command: String) -> Data {
        Data("1|\(editor.session)|\(editor.revision)|\(command)".utf8)
    }

    private func check(
        _ data: Data?, editor: DesktopTabIcon, style: String, selected: Int, emoji: String, failed: Bool = false
    ) throws {
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? NSDictionary)
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": editor.session.uuidString, "revision": editor.revision, "style": style,
                "failed": failed, "icons": ["selected": selected, "emoji": emoji] as NSDictionary,
            ])
    }

    func testMacRetainsNamedSymbolButOnlyAcceptsCommittedSingleCharacters() throws {
        let original = SpaceSymbols.presets[1].symbol
        let source = mac(workspace(icon: original))
        let menu = try request(source)
        let editor = try XCTUnwrap(menu.takeIcon(source))
        XCTAssertNil(menu.takeIcon(source))
        try check(editor.present(source), editor: editor, style: "mac", selected: -1, emoji: original)
        XCTAssertNil(editor.present(source))
        let old = try XCTUnwrap(editor.validate(revision: 1, preset: -1, emoji: original, current: source))
        for invalid in [
            "", " ", "👩‍💻x", SpaceSymbols.presets[0].symbol, "\u{0}", "a" + String(repeating: "\u{301}", count: 8192),
        ] {
            XCTAssertNil(editor.validate(revision: 1, preset: -1, emoji: invalid, current: source))
        }
        XCTAssertNil(editor.resolve(action(editor, "save|\(old)"), current: source))
        XCTAssertNil(editor.validate(revision: 1, preset: -1, emoji: original, current: source))
        XCTAssertNil(editor.validate(revision: 1, preset: 1, emoji: "", current: source))
        let text = editor.normalizeEmoji("👩‍💻x")
        XCTAssertEqual(text, "👩‍💻")
        let ticket = try XCTUnwrap(editor.validate(revision: 1, preset: -1, emoji: text, current: source))
        XCTAssertNil(editor.resolve(action(editor, "save|0\(ticket)"), current: source))
        let event = action(editor, "save|\(ticket)")
        let effect = try XCTUnwrap(editor.resolve(event, current: source))
        XCTAssertEqual(effect, .save(space: source.workspace.scope.space, tab: tab, icon: text))
        XCTAssertFalse(String(reflecting: effect).contains(text))
        XCTAssertNil(editor.resolve(event, current: source))
        XCTAssertNil(editor.present(source, failedSave: event))
    }

    func testInvalidOrWithdrawnOpeningNeverPublishes() throws {
        for icon in ["not-a-preset", "\u{0}", "x" + String(repeating: "\u{301}", count: 8192)] {
            let source = mac(workspace(icon: icon))
            let editor = try XCTUnwrap(request(source).takeIcon(source))
            XCTAssertNil(editor.present(source))
        }
        let source = mac(workspace(icon: nil))
        let editor = try XCTUnwrap(request(source).takeIcon(source))
        var denied = source
        denied.workspace.admitted = false
        XCTAssertNil(editor.present(denied))
        XCTAssertNil(editor.present(source))
    }

    func testMacWebsiteIsImmediateAndCancelNeverSaves() throws {
        for command in ["website", "cancel"] {
            let source = mac(workspace(icon: "📁"))
            let editor = try XCTUnwrap(request(source).takeIcon(source))
            try check(editor.present(source), editor: editor, style: "mac", selected: -1, emoji: "📁")
            let ticket = try XCTUnwrap(editor.validate(revision: 1, preset: -1, emoji: "🛒", current: source))
            XCTAssertEqual(
                editor.resolve(action(editor, command), current: source),
                command == "cancel" ? .cancel : .save(space: source.workspace.scope.space, tab: tab, icon: nil))
            XCTAssertNil(editor.resolve(action(editor, "save|\(ticket)"), current: source))
        }
    }

    func testIconGrantBoundToOriginalRowAndSidebar() throws {
        for change in ["icon", "selection", "scope", "access", "navigation"] {
            var model = workspace(icon: "é")
            let source = mac(model)
            let menu = try request(source)
            let second = mac(model)
            let editor = try XCTUnwrap(request(second).takeIcon(second))
            XCTAssertNotNil(editor.present(second))
            let ticket = try XCTUnwrap(editor.validate(revision: 1, preset: -1, emoji: "💻", current: second))
            if change == "icon" { model.spaces[0].tabs[1].icon = "e\u{301}" }
            if change == "selection" { model.spaces[0].selectedTabID = tab }
            if change == "navigation" { model.spaces[0].tabs[1].pendingWebNavigation = true }
            func changed(_ original: Menu.Source) -> Menu.Source {
                var current = mac(model, generation: change == "scope" ? UUID() : original.workspace.scope.generation)
                current.workspace.admitted = change != "access"
                return current
            }
            XCTAssertNil(menu.takeIcon(changed(source)))
            XCTAssertNil(menu.takeIcon(source))
            XCTAssertNil(editor.resolve(action(editor, "save|\(ticket)"), current: changed(second)))
            XCTAssertNil(editor.resolve(action(editor, "website"), current: second))
        }
    }

    func testWindowsStagesResetValidatesRawTextAndRetriesExactSubmission() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = workspace(icon: SpaceSymbols.presets[0].symbol)
        try JSONEncoder().encode(model).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        let named = SpaceSymbols.presets[1].symbol
        for (preset, text, expected) in [
            (-2, "", nil), (-1, "", nil), (-1, "👩‍💻", "👩‍💻"), (-1, named, named), (1, "", named),
        ] as [(Int, String, String?)] {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: model.selectedSpaceID, generation: UUID())
            let source = Menu.Source(
                workspace: .init(scope: scope, admitted: true, availability: .windows),
                host: .windows(row: 1, duplicate: true, window: nil, editing: .init(actions: 2, rename: 0)))
            let editor = try XCTUnwrap(request(source, owner: owner).takeIcon(source))
            try check(editor.present(source), editor: editor, style: "windows", selected: 0, emoji: "")
            XCTAssertNil(editor.resolve(action(editor, "website"), current: source))
            XCTAssertEqual(editor.normalizeEmoji("ab"), "ab")
            for (invalid, raw) in [
                (-3, ""), (SpaceSymbols.presets.count, ""), (1, "🌿"), (-2, "x"), (-1, " x "), (-1, " "),
            ] {
                XCTAssertNil(editor.validate(revision: 1, preset: invalid, emoji: raw, current: source))
            }
            let ticket = try XCTUnwrap(editor.validate(revision: 1, preset: preset, emoji: text, current: source))
            let event = action(editor, "save|\(ticket)")
            XCTAssertEqual(editor.resolve(event, current: source), .save(space: scope.space, tab: tab, icon: expected))
            XCTAssertNil(editor.resolve(event, current: source))
            XCTAssertNil(editor.present(source, failedSave: action(editor, "save|0")))
            try check(
                editor.present(source, failedSave: event), editor: editor, style: "windows", selected: preset,
                emoji: text, failed: true)
            XCTAssertEqual(editor.revision, 2)
            XCTAssertNil(editor.present(source, failedSave: event))
            XCTAssertNil(editor.resolve(event, current: source))
            var changed = source
            changed.host = .windows(row: 1, duplicate: true, window: nil, editing: .init(actions: 3, rename: 0))
            XCTAssertNil(editor.validate(revision: 2, preset: 0, emoji: "", current: changed))
            XCTAssertNil(editor.resolve(action(editor, "cancel"), current: source))
        }
        XCTAssertEqual(owner.rawSnapshot, before)
    }
}
