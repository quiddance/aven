import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfileRemovalTests: XCTestCase {
    private typealias Removal = DesktopProfileRemoval
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let generation = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let workspace: Workspace = {
        var sample = Workspace()
        sample.profiles.append(AvenProfile(name: "Work", icon: "circle.fill"))
        return sample
    }()

    private var selected: Removal.Selection { .init(profile: workspace.profiles[1].id, generation: generation) }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func facts(
        _ scope: Navigation.Scope, sample: Workspace? = nil, revision: UInt64 = 1, store: UUID? = nil,
        selection: Removal.Selection? = nil, accessible: Bool = true, granted: Bool = true
    ) -> Removal.Availability {
        let active = selection ?? selected
        return .macOS(
            .init(
                scope: scope, source: store ?? source, revision: revision, workspace: sample ?? workspace,
                profile: active.profile, accessible: accessible),
            selection: active, accessible: granted ? [active.profile] : [])
    }

    private func event(_ dialog: Removal, _ suffix: String) -> Data {
        Data("1|\(dialog.session.uuidString)|\(suffix)".utf8)
    }

    func testMacRedactedFrameAndSingleUseResponses() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        let actions: [(String, Removal.Effect)] = [("cancel", .cancel), ("confirm", .remove(selected))]
        for (action, effect) in actions {
            let dialog = Removal(navigation: navigation, macSource: source, target: selected)
            func present() -> Data? {
                dialog.present(from: scope, current: mac, admitted: true, availability: current)
            }
            func respond(_ bytes: Data) -> Removal.Effect? {
                dialog.resolve(bytes, current: mac, admitted: true, availability: current, isImporting: false)
            }
            let data = try XCTUnwrap(present())
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                [
                    "version": 1, "session": dialog.session.uuidString, "style": "mac", "name": "",
                ])
            XCTAssertNil(respond(Data("1|\(UUID().uuidString)|confirm".utf8)))
            XCTAssertEqual(respond(event(dialog, action)), effect)
            XCTAssertNil(respond(event(dialog, "confirm")))
            XCTAssertNil(respond(event(dialog, "cancel")))
            XCTAssertNil(present())
        }
        for suffix in ["confirm|1", "confirm\n", "confirm\0", "cancel|confirm", "remove"] {
            let dialog = Removal(navigation: navigation, macSource: source, target: selected)
            XCTAssertNotNil(dialog.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertNil(
                dialog.resolve(
                    event(dialog, suffix), current: mac, admitted: true, availability: current, isImporting: false))
            XCTAssertFalse(dialog.isCurrent(current: mac, admitted: true, availability: current))
        }
    }

    func testConfirmationRechecksWorkspaceReferencesAndImport() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let url = try XCTUnwrap(URL(string: "https://example.invalid/"))
        var tab = AvenTab(url: url)
        tab.profileID = selected.profile
        var tabs = workspace
        tabs.spaces[0].tabs.append(tab)
        var spaces = workspace
        spaces.spaces.append(AvenSpace(name: "Other", profileID: selected.profile))
        var archive = workspace
        archive.archivedTabs = [ArchivedTab(tab: tab, spaceID: workspace.spaces[0].id, profileID: selected.profile)]
        var glances = workspace
        glances.glances = [GlanceRecord(url: url, title: "Test", profileID: selected.profile)]
        for sample in [tabs, spaces, archive, glances, workspace] {
            let dialog = Removal(navigation: navigation, macSource: source, target: selected)
            XCTAssertNotNil(dialog.present(from: scope, current: mac, admitted: true, availability: facts(scope)))
            let action = event(dialog, "confirm")
            XCTAssertEqual(
                dialog.resolve(
                    action, current: mac, admitted: true, availability: facts(scope, sample: sample),
                    isImporting: sample == workspace), .blocked(selected))
            XCTAssertNil(
                dialog.resolve(action, current: mac, admitted: true, availability: facts(scope), isImporting: false))
        }
    }

    func testChangedAuthorityOrTargetPermanentlyInvalidatesRequest() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        var renamed = workspace
        renamed.profiles[1].name = "Other"
        var icon = workspace
        icon.profiles[1].icon = nil
        var duplicate = workspace
        duplicate.profiles.append(workspace.profiles[1])
        var last = workspace
        last.profiles.removeFirst()
        var removed = workspace
        removed.profiles.removeLast()
        for stale in [
            facts(scope, sample: renamed), facts(scope, sample: icon), facts(scope, sample: duplicate),
            facts(scope, sample: last), facts(scope, sample: removed), facts(scope, revision: 2),
            facts(scope, store: UUID()), facts(scope, accessible: false), facts(scope, granted: false),
            facts(scope, selection: .init(profile: selected.profile, generation: UUID())),
            facts(scope, selection: .init(profile: workspace.profiles[0].id, generation: generation)),
            facts(self.navigation(mac).snapshot.scope), .windows(selection: selected),
        ] {
            let dialog = Removal(navigation: navigation, macSource: source, target: selected)
            XCTAssertNotNil(dialog.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertFalse(dialog.isCurrent(current: mac, admitted: true, availability: stale))
            XCTAssertNil(
                dialog.resolve(
                    event(dialog, "confirm"), current: mac, admitted: true, availability: current, isImporting: false))
        }
        let dialog = Removal(navigation: navigation, macSource: source, target: selected)
        XCTAssertNotNil(dialog.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertNil(
            dialog.resolve(
                event(dialog, "confirm"), current: mac, admitted: false, availability: current, isImporting: false))
        XCTAssertFalse(dialog.isCurrent(current: mac, admitted: true, availability: current))
        for unavailable in [facts(scope, sample: last), facts(scope, granted: false), facts(scope, accessible: false)] {
            let unavailableDialog = Removal(navigation: navigation, macSource: source, target: selected)
            XCTAssertNil(
                unavailableDialog.present(from: scope, current: mac, admitted: true, availability: unavailable))
        }
    }

    func testWindowsLabelAccessLiveGlanceAndOwnerLifetime() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let locked = AvenProfile(name: "Locked")
        var owner: DesktopWorkspace? = try settingsProfileFixture(workspace, locked: locked, file: file)
        let original = try Data(contentsOf: file)
        let navigation = navigation(windows)
        let current = Removal.Availability.windows(selection: selected)
        let scope = navigation.snapshot.scope
        func open() throws -> Removal {
            let dialog = Removal(navigation: navigation, owner: try XCTUnwrap(owner), target: selected)
            let data = try XCTUnwrap(
                dialog.present(from: scope, current: windows, admitted: true, availability: current))
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                [
                    "version": 1, "session": dialog.session.uuidString, "style": "windows", "name": "Work",
                ])
            return dialog
        }
        func confirm(_ dialog: Removal) -> Removal.Effect? {
            dialog.resolve(
                event(dialog, "confirm"), current: windows, admitted: true, availability: current, isImporting: false)
        }
        let denied = Removal.Selection(profile: locked.id, generation: UUID())
        let inaccessible = Removal(navigation: navigation, owner: try XCTUnwrap(owner), target: denied)
        XCTAssertNil(
            inaccessible.present(
                from: scope, current: windows, admitted: true, availability: .windows(selection: denied)))
        let dialog = try open()
        let glance = UUID(), page = UUID()
        let primary = try XCTUnwrap(owner?.primaryWindowID)
        XCTAssertEqual(
            owner?.glances.register(glance, in: primary, profile: selected.profile, page: page, independent: true), true
        )
        XCTAssertEqual(confirm(dialog), .blocked(selected))
        XCTAssertEqual(owner?.glances.discard(glance, page: page), true)
        XCTAssertEqual(confirm(try open()), .remove(selected))
        XCTAssertEqual(owner?.rawSnapshot?.profiles[1].id, selected.profile)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let revoked = try open()
        owner?.protectedAccessChanged()
        XCTAssertNil(confirm(revoked))
        let closed = try open()
        owner = nil
        XCTAssertNil(confirm(closed))
    }
}
