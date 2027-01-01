import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProtectionPresentationTests: XCTestCase {
    private typealias Protection = DesktopProtectionPresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.privacy), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func event(_ pane: Protection, _ suffix: String) -> Data {
        Data("1|\(window)|\(pane.session)|\(pane.revision)|\(suffix)".utf8)
    }

    private func fallback(
        _ scope: Navigation.Scope, revision: UInt64 = 1, enabled: Bool = true, ads: Bool = true
    ) -> Protection.Availability {
        var preferences = BrowserPreferences()
        preferences.contentBlocking.blockAds = ads
        preferences.contentBlocking.blockTrackers = false
        preferences.contentBlocking.exceptions = [.init(host: "private.test", allowAds: true)]
        return .macFallback(
            .init(scope: scope, source: source, revision: revision, preferences: preferences), enabled: enabled)
    }

    func testFallbackProjectsOnlyGlobalValuesAndAcceptsOneChange() throws {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = fallback(scope)
        let actions: [(String, Protection.Effect)] = [("ads|0", .ads(false)), ("trackers|1", .trackers(true))]
        for (suffix, effect) in actions {
            let data = try XCTUnwrap(pane.present(from: scope, current: mac, admitted: true, availability: values))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(
                object,
                [
                    "version": 1, "window": window.uuidString, "session": pane.session.uuidString,
                    "revision": pane.revision, "style": "mac", "ads": true, "trackers": false, "enabled": true,
                ])
            let action = event(pane, suffix)
            XCTAssertEqual(pane.resolve(action, current: mac, admitted: true, availability: values), effect)
            XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: values))
        }
    }

    func testDisabledMalformedAndStaleRequestsConsumeOnlyTheirOwnEnvelope() throws {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = fallback(scope)
        func present(_ availability: Protection.Availability) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: availability)
        }
        let disabled = fallback(scope, enabled: false)
        let data = try XCTUnwrap(present(disabled))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["enabled"] as? Bool, false)
        let old = event(pane, "ads|0")
        XCTAssertNil(pane.resolve(old, current: mac, admitted: true, availability: disabled))
        for suffix in ["ads|1", "trackers|0", "ads|00", "ads|false", "ads|0|", "trackers|1\0", "exceptions|0"] {
            XCTAssertNotNil(present(values))
            XCTAssertNil(pane.resolve(old, current: mac, admitted: true, availability: values))
            XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: values))
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: values))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: values))
        }
        for changed in [
            fallback(scope, revision: 2), fallback(scope, ads: false), disabled, .lorica, .windows(enabled: true),
        ] {
            XCTAssertNotNil(present(values))
            XCTAssertNil(pane.resolve(event(pane, "trackers|1"), current: mac, admitted: true, availability: changed))
        }
        XCTAssertNotNil(present(values))
        XCTAssertNil(pane.resolve(event(pane, "ads|0"), current: mac, admitted: false, availability: values))
        XCTAssertNil(present(.lorica))
        XCTAssertNil(present(.windows(enabled: true)))
        let other = Protection(navigation: navigation, macSource: UUID())
        XCTAssertNil(other.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNotNil(present(values))
        XCTAssertTrue(navigation.perform(.select(.general), from: scope, current: mac, admitted: true))
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: values))
        XCTAssertNil(pane.present(from: navigation.snapshot.scope, current: mac, admitted: true, availability: values))
    }

    func testWindowsUsesCurrentPreferencesAndRechecksAccessWithoutWriting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let navigation = navigation(windows)
        let pane = Protection(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        let values = Protection.Availability.windows(enabled: true)
        func present() -> Data? { pane.present(from: scope, current: windows, admitted: true, availability: values) }
        func resolve(_ data: Data) -> Protection.Effect? {
            pane.resolve(data, current: windows, admitted: true, availability: values)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? [String: Any])
        XCTAssertEqual(frame["style"] as? String, "windows")
        XCTAssertEqual(frame["ads"] as? Bool, true)
        XCTAssertEqual(frame["trackers"] as? Bool, true)
        let first = event(pane, "trackers|0")
        try owner.mutate {
            var preferences = BrowserPreferences()
            preferences.contentBlocking.blockAds = false
            $0.preferences = preferences
        }
        XCTAssertNil(resolve(first))
        XCTAssertNotNil(present())
        owner.protectedAccessChanged()
        XCTAssertNil(resolve(event(pane, "ads|1")))
        let before = try Data(contentsOf: path)
        XCTAssertNotNil(present())
        XCTAssertEqual(resolve(event(pane, "ads|1")), .ads(true))
        XCTAssertNotNil(present())
        XCTAssertEqual(resolve(event(pane, "trackers|0")), .trackers(false))
        XCTAssertEqual(try Data(contentsOf: path), before)
        XCTAssertNotNil(present())
        pane.retire()
        XCTAssertNil(resolve(event(pane, "ads|1")))
        withExtendedLifetime(owner) {}
    }
}
