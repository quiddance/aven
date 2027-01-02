import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabSwitcherSettingsTests: XCTestCase {
    private typealias Navigation = DesktopSettingsNavigation
    private let host = Navigation.Host.windows(siteTransparency: true)

    private func fixture() throws -> (DesktopWorkspace, Navigation, DesktopTabSwitcherSettings) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        let file = path.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let navigation = Navigation(window: UUID(), host: host)
        return (owner, navigation, DesktopTabSwitcherSettings(navigation: navigation, owner: owner))
    }

    private func event(_ group: DesktopTabSwitcherSettings, _ window: UUID, _ change: String) -> Data {
        Data("1|\(window.uuidString)|\(group.session.uuidString)|\(group.revision)|\(change)".utf8)
    }

    func testWindowsSearchBackRejectsPendingSwitcherChange() throws {
        let (owner, navigation, group) = try fixture()
        let search = DesktopSettingsSearch(navigation)
        let features: Set<DesktopSettingsSearch.Feature> = [.tabSwitcher]
        XCTAssertTrue(
            navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true))
        let origin = navigation.snapshot.scope
        let results = try XCTUnwrap(
            search.suggest("Tab switcher", from: origin, current: host, features: features, admitted: true))
        let effects = try XCTUnwrap(
            search.perform(.submit(results, index: 0), from: origin, current: host, features: features, admitted: true))
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail("Missing switcher heading") }
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        let pending = event(group, scope.window, "count|7")
        let revision = owner.revision
        let preferences = owner.snapshot?.preferences
        XCTAssertTrue(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertNotNil(search.perform(.back, from: scope, current: host, features: features, admitted: true))
        XCTAssertEqual(navigation.snapshot.pane, .section(.links))
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertFalse(try group.apply(pending, current: host, admitted: true))
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(owner.snapshot?.preferences, preferences)
    }

    func testOnlyTheCurrentGeneralPresentationCanWriteOnce() throws {
        let (owner, navigation, group) = try fixture()
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        let first = event(group, scope.window, "layout|gallery")
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        XCTAssertFalse(try group.apply(first, current: host, admitted: true))
        XCTAssertFalse(try group.apply(event(group, UUID(), "count|7"), current: host, admitted: true))
        let current = event(group, scope.window, "count|7")
        XCTAssertTrue(try group.apply(current, current: host, admitted: true))
        XCTAssertFalse(try group.apply(current, current: host, admitted: true))
        XCTAssertEqual(owner.snapshot?.preferences?.tabSwitcher.count, .seven)
        XCTAssertEqual(owner.snapshot?.preferences?.tabSwitcher.layout, .list)
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        XCTAssertTrue(navigation.perform(.select(.links), from: scope, current: host, admitted: true))
        XCTAssertFalse(try group.apply(event(group, scope.window, "count|3"), current: host, admitted: true))
        XCTAssertNil(group.present(from: navigation.snapshot.scope, current: host, admitted: true))
        XCTAssertEqual(owner.snapshot?.preferences?.tabSwitcher.count, .seven)
    }

    func testStaleOrDeniedChangeCannotOverwriteNewSettings() throws {
        let (owner, navigation, group) = try fixture()
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        try owner.mutate { workspace in
            _ = workspace.updateBrowserPreferences { $0.tabSwitcher.count = .three }
        }
        XCTAssertFalse(try group.apply(event(group, scope.window, "layout|gallery"), current: host, admitted: true))
        XCTAssertEqual(owner.snapshot?.preferences?.tabSwitcher.count, .three)
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        let pending = event(group, scope.window, "count|7")
        XCTAssertFalse(try group.apply(pending, current: host, admitted: false))
        XCTAssertFalse(try group.apply(pending, current: host, admitted: true))
        XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
        group.retire()
        XCTAssertFalse(try group.apply(event(group, scope.window, "count|5"), current: host, admitted: true))
        XCTAssertEqual(owner.snapshot?.preferences?.tabSwitcher.count, .three)
    }

    func testMalformedAndUnchangedValuesNeverWrite() throws {
        let (owner, navigation, group) = try fixture()
        let scope = navigation.snapshot.scope
        let revision = owner.revision
        for key in [
            "count|07", "count|4", "scope|current", "layout|list", "count|7|", "layout|gallery\0", "",
            "count|7" + String(repeating: "x", count: 129),
        ] {
            XCTAssertNotNil(group.present(from: scope, current: host, admitted: true))
            XCTAssertFalse(try group.apply(event(group, scope.window, key), current: host, admitted: true))
            XCTAssertFalse(try group.apply(event(group, scope.window, "count|7"), current: host, admitted: true))
        }
        XCTAssertEqual(owner.revision, revision)
        let locked = Navigation.Host.macOS(
            account: .excluded, accountTitle: nil, profileAccessible: false, browserSource: true)
        let other = Navigation(window: UUID(), host: locked)
        let disabled = DesktopTabSwitcherSettings(navigation: other, owner: owner)
        XCTAssertNil(disabled.present(from: other.snapshot.scope, current: locked, admitted: true))
    }
}

extension DesktopTabSwitcherSettingsTests {
    private typealias Group = DesktopTabSwitcherSettings
    private var mac: Navigation.Host {
        .macOS(account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    }

    func testMacReturnsOneTypedChangeForTheLiveSourceOnly() throws {
        let navigation = Navigation(window: UUID(), host: mac)
        let scope = navigation.snapshot.scope
        let source = UUID()
        let group = Group(navigation: navigation, macSource: source)
        var preferences = TabSwitcherPreferences()
        preferences.count = .three
        let live = Group.MacSnapshot(scope: scope, source: source, revision: 1, value: preferences)
        let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, mac: live))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "window", "session", "revision", "layout", "count", "scope"])
        XCTAssertEqual(object["count"] as? Int, 3)
        let pick = event(group, scope.window, "layout|gallery")
        preferences.layout = .gallery
        XCTAssertEqual(group.resolveMac(pick, current: mac, admitted: true, mac: live), preferences)
        XCTAssertNil(group.resolveMac(pick, current: mac, admitted: true, mac: live))
        for change in ["count|03", "count|3", "scope|currentSpace|"] {
            XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, mac: live))
            XCTAssertNil(group.resolveMac(event(group, scope.window, change), current: mac, admitted: true, mac: live))
        }
    }

    func testMacRejectsWrongOwnerScopeAndSupersededPreferences() {
        let navigation = Navigation(window: UUID(), host: mac)
        let scope = navigation.snapshot.scope
        let source = UUID()
        let group = Group(navigation: navigation, macSource: source)
        let live = Group.MacSnapshot(scope: scope, source: source, revision: 1, value: .init())
        var changed = live.value
        changed.scope = .currentSpace
        let foreign = Navigation(window: UUID(), host: mac).snapshot.scope
        let wrongWindow = Group.MacSnapshot(scope: foreign, source: source, revision: 1, value: live.value)
        let wrongOwner = Group.MacSnapshot(scope: scope, source: UUID(), revision: 1, value: live.value)
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true))
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true, mac: wrongWindow))
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true, mac: wrongOwner))
        for stale in [
            wrongWindow, wrongOwner,
            Group.MacSnapshot(scope: scope, source: source, revision: 2, value: live.value),
            Group.MacSnapshot(scope: scope, source: source, revision: 1, value: changed),
        ] {
            XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, mac: live))
            let pick = event(group, scope.window, "count|7")
            XCTAssertNil(group.resolveMac(pick, current: mac, admitted: true, mac: stale))
            XCTAssertNil(group.resolveMac(pick, current: mac, admitted: true, mac: live))
        }
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, mac: live))
        XCTAssertNil(group.resolveMac(event(group, scope.window, "count|7"), current: mac, admitted: false, mac: live))
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, mac: live))
        XCTAssertTrue(navigation.refresh(window: scope.window, host: mac))
        XCTAssertNil(group.resolveMac(event(group, scope.window, "count|7"), current: mac, admitted: true, mac: live))
    }

    func testMacNeverUsesDesktopWorkspace() throws {
        let (owner, _, _) = try fixture()
        let navigation = Navigation(window: UUID(), host: mac)
        let scope = navigation.snapshot.scope
        let group = Group(navigation: navigation, owner: owner)
        let value = Group.MacSnapshot(scope: scope, source: UUID(), revision: 0, value: .init())
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true))
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true, mac: value))
        XCTAssertFalse(try group.apply(event(group, scope.window, "count|7"), current: mac, admitted: true))
    }
}
