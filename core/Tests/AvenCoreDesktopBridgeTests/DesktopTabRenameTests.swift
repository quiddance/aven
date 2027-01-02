import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabRenameTests: XCTestCase {
    private typealias Menu = DesktopTabMenu
    private let window = UUID(), store = UUID(), tab = UUID(), selected = UUID()
    private let title = "Café"

    private func model() -> Workspace {
        var workspace = Workspace()
        let url = URL(string: "https://example.invalid/private")!
        workspace.spaces[0].tabs = [selected, tab].map { AvenTab(id: $0, url: url, title: title) }
        workspace.spaces[0].selectedTabID = selected
        return workspace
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
        XCTAssertNil(menu.takeRename(source))
        XCTAssertNotNil(menu.present(source))
        let bytes = Data("1|\(menu.session)|1|rename".utf8)
        XCTAssertEqual(menu.resolve(bytes, current: source), .rename(space: scope.space, tab: tab))
        XCTAssertNil(menu.resolve(bytes, current: source))
        return menu
    }

    private func begin(_ source: Menu.Source, owner: DesktopWorkspace? = nil) throws -> DesktopTabRename {
        let menu = try request(source, owner: owner)
        let editor = try XCTUnwrap(menu.takeRename(source))
        XCTAssertNil(menu.takeRename(source))
        XCTAssertNotEqual(menu.session, editor.session)
        let bytes = try XCTUnwrap(editor.present(source))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        let scope = source.workspace.scope
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": editor.session.uuidString, "revision": 1,
                "style": owner == nil ? "mac" : "windows",
                "window": scope.window.uuidString, "space": scope.space.uuidString,
                "presentation": scope.generation.uuidString, "tab": tab.uuidString,
                "title": title, "draft": title, "failed": false,
            ])
        XCTAssertNil(editor.present(source))
        return editor
    }

    private func action(_ editor: DesktopTabRename, _ command: String) -> Data {
        Data("1|\(editor.session)|\(editor.revision)|\(command)".utf8)
    }

    func testMacCommitsTrimmedDraftOnceOrDiscards() throws {
        let workspace = model()
        let draft = "  New title 👩‍💻  "
        for command in ["submit", "blur", "cancel"] {
            let source = mac(workspace)
            let editor = try begin(source)
            XCTAssertTrue(editor.edit(session: editor.session, revision: 1, draft: draft, current: source))
            XCTAssertFalse(editor.edit(session: UUID(), revision: 1, draft: "wrong", current: source))
            XCTAssertNil(editor.resolve(action(editor, "submit|text"), current: source))
            let result = try XCTUnwrap(editor.resolve(action(editor, command), current: source))
            XCTAssertEqual(
                result,
                command == "cancel" ? .cancel : .save(space: workspace.selectedSpaceID, tab: tab, name: "New title 👩‍💻"))
            var output = ""
            dump(result, to: &output)
            XCTAssertFalse(output.contains("New title"))
            XCTAssertNil(editor.failedSave(revision: 1, current: source))
            XCTAssertNil(editor.resolve(action(editor, "blur"), current: source))
        }
        for value in ["", " ", title, " " + title] {
            let source = mac(workspace)
            let editor = try begin(source)
            XCTAssertTrue(editor.edit(session: editor.session, revision: 1, draft: value, current: source))
            XCTAssertEqual(editor.resolve(action(editor, "blur"), current: source), .cancel)
        }
    }

    func testRetiredMenuAndInvalidTitlesDoNotPublishAnEditor() throws {
        let source = mac(model())
        let menu = try request(source)
        menu.retire()
        XCTAssertNil(menu.takeRename(source))
        for value in ["  ", "A\nB", String(repeating: "x", count: 16385), String(repeating: "\\", count: 16384)] {
            var workspace = model()
            workspace.spaces[0].tabs[1].title = value
            let sample = mac(workspace)
            let editor = try XCTUnwrap(request(sample).takeRename(sample))
            XCTAssertNil(editor.present(sample))
            XCTAssertFalse(editor.isCurrent(sample))
        }
    }

    func testDeniedDraftCannotCommitPreviousValue() throws {
        for draft in ["a\u{0}b", String(repeating: "é", count: 8193)] {
            let source = mac(model())
            let editor = try begin(source)
            XCTAssertTrue(editor.edit(session: editor.session, revision: 1, draft: "Old", current: source))
            var output = ""
            dump(editor, to: &output)
            XCTAssertFalse(output.contains("Old"))
            XCTAssertFalse(output.contains(title))
            XCTAssertFalse(editor.edit(session: editor.session, revision: 1, draft: draft, current: source))
            XCTAssertNil(editor.resolve(action(editor, "submit"), current: source))
        }
    }

    func testOriginalRowAndAccessCheckedFromMenuUntilCommit() throws {
        for change in ["title", "navigation", "selection", "access", "grant", "scope", "identity", "host"] {
            var workspace = model()
            let source = mac(workspace)
            let menu = try request(source)
            let opening = mac(workspace)
            let editor = try begin(opening)
            XCTAssertTrue(editor.edit(session: editor.session, revision: 1, draft: "Changed", current: opening))
            switch change {
            case "title": workspace.spaces[0].tabs[1].title = "Cafe\u{301}"
            case "navigation":
                workspace.tabNavigation = [
                    tab: try XCTUnwrap(
                        TabNavigation(snapshot: [
                            "urls": [
                                "https://example.invalid/previous", workspace.spaces[0].tabs[1].url.absoluteString,
                            ],
                            "selectedIndex": 1,
                        ]))
                ]
            case "selection": workspace.spaces[0].selectedTabID = tab
            case "identity": workspace.spaces[0].tabs[1] = AvenTab(url: workspace.spaces[0].tabs[0].url, title: title)
            default: break
            }
            func changed(_ original: Menu.Source) -> Menu.Source {
                var current = mac(
                    workspace, generation: change == "scope" ? UUID() : original.workspace.scope.generation)
                if change == "access" { current.workspace.admitted = false }
                if change == "grant" {
                    current.workspace.availability = .macOS(
                        source: store, revision: 1, workspace: workspace,
                        isPrivate: false, accessible: [])
                }
                if change == "host" { current.host = .macOS(showWindow: true) }
                return current
            }
            XCTAssertNil(menu.takeRename(changed(source)), change)
            XCTAssertNil(menu.takeRename(source))
            XCTAssertNil(editor.resolve(action(editor, "submit"), current: changed(opening)), change)
            XCTAssertNil(editor.resolve(action(editor, "submit"), current: opening))
        }
    }

    func testWindowsRechecksSidebarPresentationAndRenameTicketBeforeFirstRender() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        for replace in [true, false] {
            for beforeTransfer in [true, false] {
                let shown = try XCTUnwrap(binding.present(state))
                let scope = Menu.Scope(window: state.windowID, space: state.spaceID, generation: shown.token)
                let source = Menu.Source(
                    workspace: .init(
                        scope: scope, admitted: binding.isCurrent(state, presentation: shown.token),
                        availability: .windows),
                    host: .windows(row: 1, duplicate: true, window: nil, editing: .init(actions: 2, rename: 3)))
                let menu = try request(source, owner: owner)
                let editor = beforeTransfer ? nil : menu.takeRename(source)
                var current = source
                if replace {
                    let refreshed = try XCTUnwrap(binding.present(state))
                    XCTAssertTrue(binding.isCurrent(state, presentation: refreshed.token))
                    current.workspace.admitted = binding.isCurrent(state, presentation: shown.token)
                    XCTAssertFalse(current.workspace.admitted)
                } else {
                    current.host = .windows(row: 1, duplicate: true, window: nil, editing: .init(actions: 2, rename: 0))
                }
                if beforeTransfer {
                    XCTAssertNil(menu.takeRename(current))
                } else {
                    let taken = try XCTUnwrap(editor)
                    XCTAssertNil(taken.present(current))
                    XCTAssertNil(taken.present(source))
                }
                XCTAssertNil(menu.takeRename(source))
            }
        }
    }

    func testWindowsRetryBindsExactSubmittedDraftAndLiveTicket() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        for change in ["retry", "ticket", "foreground"] {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
            let source = Menu.Source(
                workspace: .init(scope: scope, admitted: true, availability: .windows),
                host: .windows(row: 1, duplicate: true, window: nil, editing: .init(actions: 2, rename: 3)))
            let editor = try begin(source, owner: owner)
            let draft = "  Retry this  "
            XCTAssertTrue(editor.edit(session: editor.session, revision: 1, draft: draft, current: source))
            let submit = action(editor, "blur")
            let effect = DesktopTabRename.Effect.save(space: scope.space, tab: tab, name: "Retry this")
            XCTAssertEqual(editor.resolve(submit, current: source), effect)
            XCTAssertNil(editor.resolve(submit, current: source))
            XCTAssertFalse(editor.edit(session: editor.session, revision: 1, draft: "Late", current: source))
            var current = source
            if change == "ticket" {
                current.host = .windows(row: 1, duplicate: true, window: nil, editing: .init(actions: 2, rename: 4))
            }
            if change == "foreground" { current.workspace.admitted = false }
            let retry = editor.failedSave(revision: 1, current: current)
            XCTAssertNil(editor.failedSave(revision: 1, current: source))
            guard change == "retry" else {
                XCTAssertNil(retry)
                continue
            }
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(retry)) as? NSDictionary)
            XCTAssertEqual(fields["revision"] as? Int, 2)
            XCTAssertEqual(fields["draft"] as? String, draft)
            XCTAssertEqual(fields["title"] as? String, title)
            XCTAssertEqual(fields["failed"] as? Bool, true)
            XCTAssertNil(editor.resolve(submit, current: source))
            XCTAssertFalse(editor.edit(session: editor.session, revision: 1, draft: "Late", current: source))
            XCTAssertEqual(editor.resolve(action(editor, "submit"), current: source), effect)
            XCTAssertNil(editor.failedSave(revision: 1, current: source))
            XCTAssertNotNil(editor.failedSave(revision: 2, current: source))
            XCTAssertEqual(editor.resolve(action(editor, "cancel"), current: source), .cancel)
            XCTAssertNil(editor.failedSave(revision: 3, current: source))
        }
        XCTAssertEqual(owner.rawSnapshot, before)
    }
}
