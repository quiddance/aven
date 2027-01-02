import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabMenuTests: XCTestCase {
    private typealias Menu = DesktopTabMenu
    private let store = UUID(), window = UUID(), selected = UUID(), tab = UUID()

    private func model() -> Workspace {
        var workspace = Workspace()
        let url = URL(string: "https://example.invalid/secret")!
        workspace.spaces[0].tabs = [selected, tab].map { AvenTab(id: $0, url: url, title: "Same") }
        workspace.spaces[0].selectedTabID = selected
        return workspace
    }

    private func mac(_ model: Workspace, presentation: UUID = UUID(), show: Bool = true) -> Menu.Source {
        let scope = Menu.Scope(window: window, space: model.selectedSpaceID, generation: presentation)
        return .init(
            workspace: .init(
                scope: scope, admitted: true,
                availability: .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id)))),
            host: .macOS(showWindow: show))
    }

    private func menu(_ source: Menu.Source) -> Menu {
        Menu(scope: source.workspace.scope, macSource: store, tab: tab)
    }

    private func action(_ menu: Menu, _ suffix: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|\(suffix)".utf8)
    }

    private func check(_ menu: Menu, _ source: Menu.Source, duplicate: Bool = true, window: String = "enabled") throws {
        let frame = try XCTUnwrap(menu.present(source))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        let scope = source.workspace.scope
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": menu.session.uuidString, "revision": 1,
                "window": scope.window.uuidString, "space": scope.space.uuidString,
                "presentation": scope.generation.uuidString, "tab": tab.uuidString,
                "duplicate": duplicate, "newWindow": window,
            ])
    }

    func testMacBackgroundTargetIsIndependentOfSelectionAndSingleUse() throws {
        let workspace = model()
        let source = mac(workspace)
        let first = menu(source)
        try check(first, source)
        for invalid in ["duplicate|", "window\n", "duplicate|0", "Window"] {
            XCTAssertNil(first.resolve(action(first, invalid), current: source))
        }
        let request = action(first, "window")
        XCTAssertEqual(first.resolve(request, current: source), .window(space: workspace.selectedSpaceID, tab: tab))
        XCTAssertNil(first.resolve(action(first, "duplicate"), current: source))
        XCTAssertNil(first.present(source))
        let next = mac(workspace, show: false)
        let second = menu(next)
        try check(second, next, window: "hidden")
        XCTAssertNil(second.resolve(request, current: next))
        XCTAssertNil(second.resolve(action(second, "window"), current: next))
        XCTAssertEqual(
            second.resolve(action(second, "duplicate"), current: next),
            .duplicate(space: workspace.selectedSpaceID, tab: tab))
        XCTAssertEqual(workspace.spaces[0].selectedTabID, selected)
    }

    func testRejectsUnsupportedOrAmbiguousRows() {
        let changes: [(inout Workspace) -> Void] = [
            { $0.spaces[0].tabs[1].pinned = true },
            { $0.spaces[0].tabs[1].folderID = UUID() },
            { $0.spaces[0].tabs[1].pendingWebNavigation = true },
            { $0.spaces[0].setSplit([self.selected, self.tab], layout: .sideBySide) },
            { $0.spaces[0].tabs[1].url = URL(string: "about:blank")! },
            { $0.spaces[0].tabs[0].id = self.tab },
            { $0.selectedSpaceID = UUID() },
        ]
        for change in changes {
            var workspace = model()
            change(&workspace)
            let source = mac(workspace)
            XCTAssertNil(menu(source).present(source))
        }
    }

    func testRechecksRowPresentationAndDuplicateDestinationAfterDismissal() throws {
        var workspace = model()
        let profile = AvenProfile(name: "Other")
        workspace.profiles.append(profile)
        var changes = [mac(workspace)]
        let source = mac(workspace)
        let presentation = source.workspace.scope.generation
        var edited = workspace
        edited.spaces[0].tabs[1].title = "New"
        changes.append(mac(edited, presentation: presentation))
        edited = workspace
        edited.websiteProfiles = ["example.invalid": profile.id]
        changes.append(mac(edited, presentation: presentation))
        var denied = source
        denied.workspace.admitted = false
        changes.append(denied)
        changes.append(mac(workspace, presentation: presentation, show: false))
        for changed in changes {
            let current = menu(source)
            try check(current, source)
            XCTAssertNil(current.resolve(action(current, "duplicate"), current: changed))
            XCTAssertFalse(current.isCurrent(source))
        }
        let dismissed = menu(source)
        try check(dismissed, source)
        dismissed.retire()
        XCTAssertNil(dismissed.resolve(action(dismissed, "window"), current: source))
    }

    func testIdenticalSidebarRefreshRevokesPreviousMenuPresentation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let shown = try XCTUnwrap(binding.present(state))
        let scope = Menu.Scope(window: state.windowID, space: state.spaceID, generation: shown.token)
        let opening = Menu(scope: scope, owner: owner, tab: tab)
        var source = Menu.Source(
            workspace: .init(
                scope: scope, admitted: binding.isCurrent(state, presentation: shown.token), availability: .windows),
            host: .windows(row: 4, duplicate: true, window: 5))
        try check(opening, source)
        let refreshed = try XCTUnwrap(binding.present(state))
        XCTAssertNotEqual(shown.token, refreshed.token)
        XCTAssertTrue(binding.isCurrent(state))
        XCTAssertTrue(binding.isCurrent(state, presentation: refreshed.token))
        source.workspace.admitted = binding.isCurrent(state, presentation: shown.token)
        XCTAssertFalse(source.workspace.admitted)
        XCTAssertNil(opening.resolve(action(opening, "duplicate"), current: source))
        binding.retire()
        XCTAssertFalse(binding.isCurrent(state, presentation: refreshed.token))
    }

    func testWindowsTicketIdentityAvailabilityAndNoCommit() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let revision = owner.revision
        let space = workspace.selectedSpaceID
        func open(_ host: Menu.Host) -> (Menu, Menu.Source) {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: space, generation: UUID())
            return (
                Menu(scope: scope, owner: owner, tab: tab),
                .init(workspace: .init(scope: scope, admitted: true, availability: .windows), host: host)
            )
        }
        let (missing, invalid) = open(.windows(row: 0, duplicate: true, window: 1))
        XCTAssertNil(missing.present(invalid))
        let (disabled, denied) = open(.windows(row: 3, duplicate: false, window: 0))
        try check(disabled, denied, duplicate: false, window: "disabled")
        for key in ["duplicate", "window"] {
            XCTAssertNil(disabled.resolve(action(disabled, key), current: denied))
        }
        let (copy, current) = open(.windows(row: 4, duplicate: true, window: nil))
        try check(copy, current, window: "hidden")
        XCTAssertEqual(copy.resolve(action(copy, "duplicate"), current: current), .duplicate(space: space, tab: tab))
        let active = Menu.Host.windows(row: 5, duplicate: true, window: 6)
        for changed in [
            Menu.Host.windows(row: 7, duplicate: true, window: 6),
            .windows(row: 5, duplicate: true, window: 7), .windows(row: 5, duplicate: false, window: 6),
        ] {
            let (stale, original) = open(active)
            try check(stale, original)
            var fresh = original
            fresh.host = changed
            XCTAssertNil(stale.resolve(action(stale, "window"), current: fresh))
            XCTAssertFalse(stale.isCurrent(original))
        }
        let (show, visible) = open(active)
        try check(show, visible)
        XCTAssertEqual(show.resolve(action(show, "window"), current: visible), .window(space: space, tab: tab))
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(owner.rawSnapshot?.spaces[0].selectedTabID, selected)
        XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.map(\.id), [selected, tab])
        let (revoked, old) = open(active)
        try check(revoked, old)
        owner.protectedAccessChanged()
        XCTAssertNil(revoked.resolve(action(revoked, "window"), current: old))
    }
}
