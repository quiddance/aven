import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPinnedURLMenuTests: XCTestCase {
    private typealias Menu = DesktopPinnedURLMenu
    private let store = UUID()
    private let saved = "https://saved.invalid/"
    private let current = "https://current.invalid/"

    private func fixture() throws -> Workspace {
        var model = Workspace()
        var space = AvenSpace(name: "Inactive", profileID: model.profiles[0].id)
        let home = AvenTab(url: try XCTUnwrap(URL(string: saved)), pinned: true)
        var away = AvenTab(url: try XCTUnwrap(URL(string: current)), pinned: true)
        away.pinnedURL = home.url
        var pending = away
        pending.id = UUID()
        pending.pendingWebNavigation = true
        space.tabs = [away, home, pending]
        model.spaces.append(space)
        return model
    }

    private func mac(_ workspace: Workspace, _ scope: Menu.Scope) -> Menu.Source {
        .init(
            scope: scope, admitted: true,
            availability: .macOS(
                source: store, revision: 1, workspace: workspace, isPrivate: false,
                accessible: [workspace.profiles[0].id]))
    }

    private func check(_ menu: Menu, _ context: Menu.Source, canReplace: Bool) throws {
        let frame = try XCTUnwrap(menu.present(context))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(
            fields, ["version": 1, "session": menu.session.uuidString, "revision": 1, "canReplace": canReplace])
        XCTAssertTrue(menu.isCurrent(context))
    }

    private func command(_ menu: Menu, _ suffix: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|\(suffix)".utf8)
    }

    func testMacSelectionAndFreshEditorDoNotReplay() throws {
        var model = try fixture()
        let space = model.spaces[1]
        let scope = Menu.Scope(window: UUID(), space: space.id, generation: UUID())
        let source = mac(model, scope)
        for (index, pin) in space.tabs.enumerated() {
            let menu = Menu(scope: scope, macSource: store, tab: pin.id)
            try check(menu, source, canReplace: index != 1)
            for invalid in ["edit|1", "replace\n", "Replace", "save|1"] {
                XCTAssertNil(menu.resolve(command(menu, invalid), current: source))
            }
            let replace = command(menu, "replace")
            if index == 1 {
                XCTAssertNil(menu.resolve(replace, current: source))
                XCTAssertEqual(
                    menu.resolve(command(menu, "edit"), current: source),
                    .edit(space: space.id, tab: pin.id, address: saved))
            } else {
                XCTAssertEqual(
                    menu.resolve(replace, current: source),
                    .replace(space: space.id, tab: pin.id, address: current))
            }
            XCTAssertNil(menu.resolve(replace, current: source))
            XCTAssertNil(menu.resolve(command(menu, "edit"), current: source))
            XCTAssertNil(menu.present(source))
        }
        model.spaces[1].tabs[0].pinnedURL = nil
        let fallback = mac(model, scope)
        let tab = space.tabs[0].id
        let menu = Menu(scope: scope, macSource: store, tab: tab)
        try check(menu, fallback, canReplace: false)
        let edit = command(menu, "edit")
        XCTAssertEqual(menu.resolve(edit, current: fallback), .edit(space: space.id, tab: tab, address: current))
        let next = mac(model, .init(window: scope.window, space: space.id, generation: UUID()))
        let editor = try XCTUnwrap(menu.takeEditor(next))
        XCTAssertNil(menu.takeEditor(next))
        XCTAssertNotNil(editor.present(next))
        XCTAssertNotEqual(editor.session, menu.session)
        XCTAssertNil(editor.resolve(edit, current: next))
        XCTAssertNil(menu.resolve(edit, current: fallback))
    }

    func testEditTransferBindsOriginalPinUntilFirstFrame() throws {
        let model = try fixture()
        let space = model.spaces[1]
        let scope = Menu.Scope(window: UUID(), space: space.id, generation: UUID())
        let original = mac(model, scope)
        let next = Menu.Scope(window: scope.window, space: space.id, generation: UUID())
        let valid = mac(model, next)
        func select() throws -> Menu {
            let menu = Menu(scope: scope, macSource: store, tab: space.tabs[0].id)
            try check(menu, original, canReplace: true)
            XCTAssertNotNil(menu.resolve(command(menu, "edit"), current: original))
            return menu
        }

        let dismissed = try select()
        dismissed.retire()
        XCTAssertNil(dismissed.takeEditor(valid))
        var denied = valid
        denied.availability = .macOS(source: store, revision: 1, workspace: model, isPrivate: false, accessible: [])
        var revised = valid
        revised.availability = .macOS(
            source: store, revision: 2, workspace: model, isPrivate: false,
            accessible: [model.profiles[0].id])
        var removed = model
        removed.spaces[1].tabs.removeFirst()
        var moved = model
        moved.spaces[1].tabs[0].folderID = UUID()
        var savedChanged = model
        savedChanged.spaces[1].tabs[0].pinnedURL = try XCTUnwrap(URL(string: "https://another.invalid/"))
        var currentChanged = model
        currentChanged.spaces[1].tabs[0].url = try XCTUnwrap(URL(string: "https://changed.invalid/"))
        var pending = model
        pending.spaces[1].tabs[0].pendingWebNavigation = true
        for change in [
            original, denied, revised, mac(removed, next), mac(moved, next), mac(savedChanged, next),
            mac(currentChanged, next), mac(pending, next),
            mac(model, .init(window: UUID(), space: space.id, generation: UUID())),
            mac(model, .init(window: scope.window, space: model.spaces[0].id, generation: UUID())),
        ] {
            let rejected = try select()
            XCTAssertNil(rejected.takeEditor(change))
            XCTAssertNil(rejected.takeEditor(valid))
            let menu = try select()
            let editor = try XCTUnwrap(menu.takeEditor(valid))
            XCTAssertNil(editor.present(change))
            XCTAssertNil(editor.present(valid))
            XCTAssertNil(menu.takeEditor(valid))
        }
    }

    func testLateCallbacksAndDismissalAreTerminal() throws {
        var model = try fixture()
        let space = model.spaces[1]
        let scope = Menu.Scope(window: UUID(), space: space.id, generation: UUID())
        let source = mac(model, scope)
        let first = Menu(scope: scope, macSource: store, tab: space.tabs[0].id)
        try check(first, source, canReplace: true)
        let stale = command(first, "edit")
        first.retire()
        XCTAssertNil(first.resolve(stale, current: source))
        XCTAssertNil(first.present(source))

        let menu = Menu(scope: scope, macSource: store, tab: space.tabs[0].id)
        try check(menu, source, canReplace: true)
        XCTAssertNil(menu.resolve(stale, current: source))
        XCTAssertTrue(menu.isCurrent(source))
        model.spaces[1].tabs[0].pendingWebNavigation = true
        XCTAssertNil(menu.resolve(stale, current: mac(model, scope)))
        XCTAssertNil(menu.resolve(command(menu, "edit"), current: source))
    }

    func testWindowsPendingAndAccessChanges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = try fixture()
        let owner = try settingsProfileFixture(model, locked: AvenProfile(name: "Locked"), file: file)
        let before = owner.rawSnapshot
        let space = model.spaces[1]
        let scope = Menu.Scope(window: owner.primaryWindowID, space: space.id, generation: UUID())
        let source = Menu.Source(scope: scope, admitted: true, availability: .windows)
        for (index, pin) in space.tabs.enumerated() {
            let menu = Menu(scope: scope, owner: owner, tab: pin.id)
            try check(menu, source, canReplace: index == 0)
            if index == 0 {
                XCTAssertEqual(
                    menu.resolve(command(menu, "replace"), current: source),
                    .replace(space: space.id, tab: pin.id, address: current))
            } else {
                XCTAssertNil(menu.resolve(command(menu, "replace"), current: source))
                XCTAssertEqual(
                    menu.resolve(command(menu, "edit"), current: source),
                    .edit(space: space.id, tab: pin.id, address: saved))
            }
        }
        let menu = Menu(scope: scope, owner: owner, tab: space.tabs[0].id)
        try check(menu, source, canReplace: true)
        let editing = Menu(scope: scope, owner: owner, tab: space.tabs[0].id)
        try check(editing, source, canReplace: true)
        XCTAssertNotNil(editing.resolve(command(editing, "edit"), current: source))
        var next = source
        next.scope = .init(window: scope.window, space: space.id, generation: UUID())
        let editor = try XCTUnwrap(editing.takeEditor(next))
        owner.protectedAccessChanged()
        XCTAssertNil(editor.present(next))
        XCTAssertNil(editing.takeEditor(next))
        XCTAssertNil(menu.resolve(command(menu, "replace"), current: source))
        XCTAssertEqual(owner.rawSnapshot, before)
    }
}
