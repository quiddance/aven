import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopMoveMenuTests: XCTestCase {
    private typealias Menu = DesktopMoveMenu
    private let store = UUID()
    private let window = UUID()
    private let generation = UUID()
    private let tab = UUID()

    private func fixture(pinned: Bool = false) throws -> Workspace {
        var model = Workspace()
        let profile = AvenProfile(name: "Other")
        model.profiles.append(profile)
        var source = AvenSpace(name: "Personal", profileID: profile.id)
        source.tabs = [AvenTab(id: tab, url: try XCTUnwrap(URL(string: "https://page.invalid/")), pinned: pinned)]
        model.spaces.append(source)
        return model
    }

    private func mac(_ model: Workspace, grants: Set<UUID>? = nil, revision: UInt64 = 1) -> Menu.Source {
        .init(
            scope: .init(window: window, space: model.spaces[1].id, generation: generation), admitted: true,
            availability: .macOS(
                source: store, revision: revision, workspace: model, isPrivate: false,
                accessible: grants ?? Set(model.profiles.map(\.id))))
    }

    private func action(_ menu: Menu, _ suffix: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|\(suffix)".utf8)
    }

    private func check(_ menu: Menu, _ current: Menu.Source, windows: Bool = false) throws {
        let frame = try XCTUnwrap(menu.present(current))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        var spaces: [[String: Any]] = [
            ["name": "Personal", "enabled": true], ["name": "Personal", "enabled": !windows],
        ]
        if windows {
            // settingsProfileFixture loads the sealed v2 snapshot only on Windows.
            // Other hosts exercise the Windows menu using the unsealed seed.
            #if os(Windows)
                let lockedName = "Private Space"
            #else
                let lockedName = "Private"
            #endif
            spaces.append(["name": lockedName, "enabled": false])
        }
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": menu.session.uuidString, "revision": 1, "spaces": spaces, "current": 1,
            ])
        XCTAssertTrue(menu.isCurrent(current))
    }

    func testMacInactiveSourceAndDuplicateLabels() throws {
        for pinned in [false, true] {
            let model = try fixture(pinned: pinned)
            let source = mac(model)
            let menu = Menu(scope: source.scope, macSource: store, tab: tab)
            try check(menu, source)
            for bad in ["move|-1", "move|00", "move|+0", "move|2", "move|0\n", "new|", "assign|0"] {
                XCTAssertNil(menu.resolve(action(menu, bad), current: source))
            }
            let move = action(menu, "move|0")
            XCTAssertEqual(
                menu.resolve(move, current: source),
                .move(space: source.scope.space, tab: tab, destination: model.spaces[0].id))
            XCTAssertNil(menu.resolve(move, current: source))
            XCTAssertNil(menu.present(source))
            let same = Menu(scope: source.scope, macSource: store, tab: tab)
            try check(same, source)
            XCTAssertNil(same.resolve(action(same, "move|1"), current: source))
            XCTAssertNil(same.resolve(action(same, "new"), current: source))
            let fresh = Menu(scope: source.scope, macSource: store, tab: tab)
            try check(fresh, source)
            XCTAssertNil(fresh.resolve(move, current: source))
            XCTAssertEqual(
                fresh.resolve(action(fresh, "new"), current: source), .newSpace(space: source.scope.space, tab: tab))
            XCTAssertNil(fresh.resolve(action(fresh, "new"), current: source))
        }
    }

    func testMacStoreRefusalAndStaleEvidence() throws {
        let model = try fixture()
        let source = mac(model)
        let denied = mac(model, grants: [model.spaces[1].profileID])
        let blocked = Menu(scope: source.scope, macSource: store, tab: tab)
        try check(blocked, denied)
        XCTAssertNil(blocked.resolve(action(blocked, "move|0"), current: denied))
        XCTAssertFalse(blocked.isCurrent(denied))
        var changes = [denied, mac(model, revision: 2)]
        var changed = source
        changed.admitted = false
        changes.append(changed)
        var replaced = model
        replaced.spaces[0].id = UUID()
        changes.append(mac(replaced))
        replaced = model
        replaced.spaces[1].tabs[0].url = try XCTUnwrap(URL(string: "https://changed.invalid/"))
        changes.append(mac(replaced))
        for stale in changes {
            let menu = Menu(scope: source.scope, macSource: store, tab: tab)
            try check(menu, source)
            XCTAssertNil(menu.resolve(action(menu, "new"), current: stale))
            XCTAssertFalse(menu.isCurrent(source))
        }
        let dismissed = Menu(scope: source.scope, macSource: store, tab: tab)
        try check(dismissed, source)
        dismissed.retire()
        XCTAssertNil(dismissed.resolve(action(dismissed, "move|0"), current: source))
    }

    func testLimitsAndSourceScope() throws {
        var model = try fixture(pinned: true)
        func present(_ model: Workspace) -> Data? {
            let source = mac(model)
            return Menu(scope: source.scope, macSource: store, tab: tab).present(source)
        }
        model.spaces[1].tabs[0].folderID = UUID()
        XCTAssertNil(present(model))
        model.spaces[1].tabs[0].folderID = nil
        model.spaces[1].tabs[0].essential = true
        XCTAssertNil(present(model))
        model.spaces[1].tabs[0].essential = nil
        for invalid in ["", " ", "a\n", "b\u{2028}", "c\u{2029}", String(repeating: "é", count: 129)] {
            model.spaces[0].name = invalid
            XCTAssertNil(present(model))
        }
        let profile = model.profiles[0].id
        model.spaces[0].name = "A"
        for _ in 2..<254 { model.spaces.append(AvenSpace(name: "A", profileID: profile)) }
        XCTAssertNotNil(present(model))
        model.spaces.append(AvenSpace(name: "A", profileID: profile))
        XCTAssertNil(present(model))
        model.spaces.removeLast()
        for i in model.spaces.indices { model.spaces[i].name = String(repeating: "A", count: 256) }
        XCTAssertNil(present(model))
        model.spaces[0].id = model.spaces[1].id
        model.spaces = Array(model.spaces.prefix(2))
        XCTAssertNil(present(model))
    }

    func testWindowsPreviewPreservesPendingPlanAndRejectsLockedAndCurrent() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var model = try fixture(pinned: true)
        var pending = model.spaces[1].tabs[0]
        pending.id = UUID()
        pending.pendingWebNavigation = true
        model.spaces[1].tabs.append(pending)
        let owner = try settingsProfileFixture(model, locked: AvenProfile(name: "Secret"), file: file)
        let scope = Menu.Scope(window: owner.primaryWindowID, space: model.spaces[1].id, generation: generation)
        let source = Menu.Source(scope: scope, admitted: true, availability: .windows)
        XCTAssertNil(Menu(scope: scope, owner: owner, tab: pending.id).present(source))
        let before = owner.rawSnapshot
        let plan = try owner.prepareSpaceChange(
            in: nil, operation: .transfer, space: scope.space, name: "", method: nil,
            target: model.spaces[0].id, moving: tab)
        let menu = Menu(scope: scope, owner: owner, tab: tab)
        try check(menu, source, windows: true)
        for index in [1, 2] {
            XCTAssertNil(menu.resolve(action(menu, "move|\(index)"), current: source))
        }
        XCTAssertEqual(
            menu.resolve(action(menu, "move|0"), current: source),
            .move(space: scope.space, tab: tab, destination: model.spaces[0].id))
        XCTAssertEqual(owner.nextSpaceProfileToken, plan.token)
        XCTAssertEqual(owner.spaceProfilePlans[scope.window]?.token, plan.token)
        XCTAssertEqual(owner.rawSnapshot, before)
        let stale = Menu(scope: scope, owner: owner, tab: tab)
        try check(stale, source, windows: true)
        owner.protectedAccessChanged()
        XCTAssertNil(stale.resolve(action(stale, "new"), current: source))
    }
}
