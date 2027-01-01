import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopIconPresetsTests: XCTestCase {
    private typealias Icons = DesktopIconPresets
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.icon), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func event(_ pane: Icons, _ suffix: String) -> Data {
        Data("1|\(window)|\(pane.session)|\(pane.revision)|\(suffix)".utf8)
    }

    private func frame(_ data: Data?) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? NSDictionary)
    }

    private func workspace() throws -> DesktopWorkspace {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        return try DesktopWorkspace(path: path.path)
    }

    func testMacImmediateProposalsAndNativeFallbackForActiveOrSavedDesigns() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Icons(navigation: navigation, macSource: source)
        var preferences = BrowserPreferences()
        preferences.icon = "cobalt"
        func sample(_ revision: UInt64 = 1, enabled: Bool = true, source: UUID? = nil) -> Icons.Availability {
            .mac(
                .init(scope: scope, source: source ?? self.source, revision: revision, preferences: preferences),
                enabled: enabled)
        }
        func present(_ value: Icons.Availability) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: value)
        }
        let data = try frame(present(sample()))
        XCTAssertEqual(
            data,
            [
                "version": 1, "window": window.uuidString, "session": pane.session.uuidString, "revision": 1,
                "style": "mac", "enabled": true, "current": "cobalt", "preview": "cobalt", "canApply": false,
                "choices": AppIconPreset.allCases.map { ["preset": $0.rawValue, "artwork": true] as NSDictionary },
            ])
        for preset in AppIconPreset.allCases {
            XCTAssertNotNil(present(sample()))
            let select = event(pane, "select|\(preset.rawValue)")
            XCTAssertEqual(
                pane.resolve(select, current: mac, admitted: true, availability: sample()),
                .apply(expected: .cobalt, requested: preset))
            XCTAssertNil(pane.resolve(select, current: mac, admitted: true, availability: sample()))
        }
        for invalid in ["select|Ivory", "select|0", "select|ivory|", "select|ivory\0", "reset|1", "apply|1"] {
            XCTAssertNotNil(present(sample()))
            XCTAssertNil(pane.resolve(event(pane, invalid), current: mac, admitted: true, availability: sample()))
            XCTAssertNil(
                pane.resolve(event(pane, "select|ember"), current: mac, admitted: true, availability: sample()))
        }
        XCTAssertNil(present(sample(source: UUID())))
        XCTAssertNotNil(present(sample(enabled: false)))
        XCTAssertNil(
            pane.resolve(
                event(pane, "select|ember"), current: mac, admitted: true, availability: sample(enabled: false)))
        XCTAssertNotNil(present(sample()))
        XCTAssertNil(pane.resolve(event(pane, "select|ivory"), current: mac, admitted: true, availability: sample(2)))
        XCTAssertNotNil(present(sample()))
        preferences.customIcon = AppIconDesign(.ember)
        XCTAssertNil(pane.resolve(event(pane, "select|ivory"), current: mac, admitted: true, availability: sample()))
        XCTAssertNil(present(sample()))
        preferences.icon = "midnight"
        XCTAssertNil(preferences.customIcon)
        XCTAssertNotNil(preferences.savedIcon)
        XCTAssertNil(present(sample()))
    }

    func testWindowsPreviewResetAndApplyAreReversibleAndDoNotWrite() throws {
        let owner = try workspace()
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Icons(navigation: navigation, owner: owner)
        let values = Icons.Availability.windows(
            enabled: true, readable: true, available: [.ivory, .ember], artwork: [.ivory])
        let revision = owner.revision
        func present() throws -> NSDictionary {
            try frame(
                pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: values))
        }
        func resolve(_ data: Data) -> Icons.Effect? {
            pane.resolve(data, current: windows, admitted: true, availability: values)
        }
        let initial = try present()
        XCTAssertEqual(
            initial["choices"] as? NSArray,
            [
                ["preset": "ivory", "artwork": true], ["preset": "ember", "artwork": false],
            ])
        XCTAssertEqual(initial["canApply"] as? Bool, true)
        let request = event(pane, "select|ember")
        XCTAssertEqual(resolve(request), .preview(.ember))
        XCTAssertNil(resolve(request))
        let preview = try present()
        XCTAssertEqual(preview["current"] as? String, "ivory")
        XCTAssertEqual(preview["preview"] as? String, "ember")
        XCTAssertNil(resolve(request))
        XCTAssertEqual(resolve(event(pane, "reset|1")), .preview(.ivory))
        XCTAssertEqual(try present()["preview"] as? String, "ivory")
        XCTAssertEqual(resolve(event(pane, "apply|1")), .apply(expected: .ivory, requested: .ivory))
        _ = try present()
        XCTAssertEqual(resolve(event(pane, "select|ember")), .preview(.ember))
        _ = try present()
        let apply = event(pane, "apply|1")
        XCTAssertEqual(resolve(apply), .apply(expected: .ivory, requested: .ember))
        XCTAssertNil(resolve(apply))
        XCTAssertEqual(try present()["preview"] as? String, "ivory")
        XCTAssertEqual(owner.revision, revision)
    }

    func testWindowsMissingAssetsUnreadableAndDisabled() throws {
        let owner = try workspace()
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Icons(navigation: navigation, owner: owner)
        func present(_ values: Icons.Availability) throws -> NSDictionary {
            try frame(
                pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: values))
        }
        let partial = Icons.Availability.windows(enabled: true, readable: true, available: [.ember], artwork: [])
        for suffix in ["apply|1", "select|ivory", "reset|1", "apply|0", "select|custom"] {
            let data = try present(partial)
            XCTAssertEqual(data["canApply"] as? Bool, false)
            XCTAssertEqual(data["current"] as? String, "ivory")
            XCTAssertNil(pane.resolve(event(pane, suffix), current: windows, admitted: true, availability: partial))
        }
        let empty = try present(.windows(enabled: true, readable: true, available: [], artwork: []))
        XCTAssertEqual(empty["choices"] as? NSArray, [])
        XCTAssertEqual(empty["canApply"] as? Bool, false)
        for readable in [false, true] {
            let values = Icons.Availability.windows(
                enabled: !readable, readable: readable, available: [.ivory], artwork: [.ivory])
            for suffix in ["select|ivory", "apply|1", "reset|1"] {
                let data = try present(values)
                XCTAssertEqual(data["enabled"] as? Bool, false)
                XCTAssertEqual(data["current"] as? String, readable ? "ivory" : nil)
                XCTAssertEqual(data["preview"] as? String, readable ? "ivory" : nil)
                XCTAssertNil(pane.resolve(event(pane, suffix), current: windows, admitted: true, availability: values))
            }
        }
    }

    func testWindowsAccessNavigationAndSnapshotChangesDiscardThePreview() throws {
        let owner = try workspace()
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Icons(navigation: navigation, owner: owner)
        let values = Icons.Availability.windows(
            enabled: true, readable: true, available: [.ivory, .ember], artwork: [.ivory])
        func present() throws -> NSDictionary {
            try frame(
                pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: values))
        }
        func select() throws {
            XCTAssertEqual(try present()["preview"] as? String, "ivory")
            XCTAssertEqual(
                pane.resolve(event(pane, "select|ember"), current: windows, admitted: true, availability: values),
                .preview(.ember))
        }
        try select()
        XCTAssertFalse(pane.isCurrent(current: windows, admitted: false, availability: values))
        try select()
        pane.retire()
        try select()
        XCTAssertEqual(try present()["preview"] as? String, "ember")
        owner.protectedAccessChanged()
        XCTAssertNil(pane.resolve(event(pane, "apply|1"), current: windows, admitted: true, availability: values))
        try select()
        _ = try present()
        let stale = event(pane, "apply|1")
        let changed = Icons.Availability.windows(enabled: true, readable: true, available: [.ivory], artwork: [.ivory])
        XCTAssertFalse(pane.isCurrent(current: windows, admitted: true, availability: changed))
        XCTAssertNil(pane.resolve(stale, current: windows, admitted: true, availability: values))
        try select()
        _ = try present()
        XCTAssertTrue(
            navigation.perform(.select(.general), from: navigation.snapshot.scope, current: windows, admitted: true))
        XCTAssertNil(pane.resolve(event(pane, "apply|1"), current: windows, admitted: true, availability: values))
        XCTAssertTrue(
            navigation.perform(.select(.icon), from: navigation.snapshot.scope, current: windows, admitted: true))
        try select()
        _ = try present()
        try owner.mutate {
            var preferences = BrowserPreferences()
            preferences.icon = "midnight"
            $0.preferences = preferences
        }
        XCTAssertNil(pane.resolve(event(pane, "apply|1"), current: windows, admitted: true, availability: values))
        XCTAssertEqual(try present()["preview"] as? String, "midnight")
        try owner.mutate {
            var preferences = BrowserPreferences()
            preferences.customIcon = AppIconDesign(.ivory)
            $0.preferences = preferences
        }
        XCTAssertNil(
            pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: values))
    }
}
