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

    private func diagnostics(
        _ scope: Navigation.Scope, source: UUID? = nil, revision: UInt64 = 27, style: Navigation.Host? = nil,
        enabled: Bool = false, paused: Bool = false, retry: Bool = false, warning: String? = nil
    ) -> Protection.Diagnostics {
        .init(
            scope: scope, source: source ?? self.source, revision: revision, style: style ?? mac,
            enabled: enabled, paused: paused, retry: retry, warning: warning)
    }

    func testDiagnosticsProjectsOnlySummaryAndKeepsSeparateSwitchGates() throws {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = fallback(scope, enabled: false)
        let off = diagnostics(scope)
        let on = diagnostics(scope, enabled: true)
        let paused = diagnostics(scope, paused: true)
        let retry = diagnostics(scope, retry: true, warning: "Retry turning off.")
        let both = diagnostics(scope, paused: true, retry: true, warning: "Recording is paused.")
        func present(_ state: Protection.Diagnostics?) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: values, diagnostics: state)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(both))) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "version": 1, "window": window.uuidString, "session": pane.session.uuidString, "revision": 1,
                "style": "mac", "ads": true, "trackers": false, "enabled": false,
                "diagnostics": ["enabled": false, "paused": true, "retry": true, "warning": "Recording is paused."],
            ])
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(off))) as? NSDictionary)
        XCTAssertEqual(plain["diagnostics"] as? NSDictionary, ["enabled": false, "paused": false, "retry": false])
        let requests: [(Protection.Diagnostics?, String, Protection.Effect?)] = [
            (off, "shareDiagnostics|1", .diagnostics(true)), (on, "shareDiagnostics|0", .diagnostics(false)),
            (off, "shareDiagnostics|0", nil), (on, "shareDiagnostics|1", nil), (on, "retry|1", nil),
            (paused, "shareDiagnostics|1", nil), (paused, "retry|1", nil), (retry, "shareDiagnostics|1", nil),
            (retry, "retry|1", .retryDiagnostics), (both, "retry|1", .retryDiagnostics),
            (both, "shareDiagnostics|1", nil), (off, "ads|0", nil), (off, "shareDiagnostics|01", nil),
            (off, "shareDiagnostics|1|", nil), (retry, "retry|0", nil), (retry, "retry|1\n", nil),
            (nil, "shareDiagnostics|1", nil), (nil, "retry|1", nil),
            (off, "diagnostics|1", nil), (on, "diagnostics|0", nil),
            (off, "localDiagnostics|1", nil), (on, "localDiagnostics|0", nil),
        ]
        for (state, suffix, expected) in requests {
            XCTAssertNotNil(present(state))
            let action = event(pane, suffix)
            XCTAssertEqual(
                pane.resolve(action, current: mac, admitted: true, availability: values, diagnostics: state), expected)
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: values, diagnostics: state))
            XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: values, diagnostics: state))
        }
        let active = fallback(scope)
        XCTAssertNotNil(
            pane.present(from: scope, current: mac, admitted: true, availability: active, diagnostics: both))
        XCTAssertEqual(
            pane.resolve(event(pane, "ads|0"), current: mac, admitted: true, availability: active, diagnostics: both),
            .ads(false))
    }

    func testDiagnosticsRechecksSourceScopeAndRevisionAndBoundsWarnings() {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = fallback(scope)
        func present(_ state: Protection.Diagnostics) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: values, diagnostics: state)
        }
        let limit = String(repeating: "é", count: 2048)
        XCTAssertNotNil(present(diagnostics(scope, warning: limit)))
        for warning in ["", "　", "warning\n", "a\0b", limit + "x"] {
            XCTAssertNil(present(diagnostics(scope, warning: warning)))
        }
        let foreign = [
            diagnostics(scope, source: UUID()), diagnostics(scope, style: windows),
            diagnostics(self.navigation(mac).snapshot.scope),
        ]
        for state in foreign { XCTAssertNil(present(state)) }
        let changed: [Protection.Diagnostics?] = [
            nil, diagnostics(scope, revision: 28), diagnostics(scope, enabled: true), diagnostics(scope, paused: true),
            diagnostics(scope, retry: true), diagnostics(scope, warning: "Changed"),
        ]
        for state in changed + foreign.map(Optional.some) {
            XCTAssertNotNil(present(diagnostics(scope)))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: values, diagnostics: state))
            XCTAssertNil(
                pane.resolve(
                    event(pane, "shareDiagnostics|1"), current: mac, admitted: true, availability: values,
                    diagnostics: state
                ))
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
        for enabled in [false, true] {
            let state = diagnostics(scope, source: owner.primaryWindowID, style: windows, enabled: enabled)
            let value = enabled ? "0" : "1"
            for command in ["diagnostics", "shareDiagnostics", "localDiagnostics"] {
                XCTAssertNotNil(
                    pane.present(
                        from: scope, current: windows, admitted: true, availability: values, diagnostics: state))
                let request = event(pane, "\(command)|\(value)")
                let effect = pane.resolve(
                    request, current: windows, admitted: true, availability: values, diagnostics: state)
                XCTAssertEqual(effect, command == "localDiagnostics" ? .diagnostics(!enabled) : nil)
                XCTAssertNil(
                    pane.resolve(request, current: windows, admitted: true, availability: values, diagnostics: state))
            }
        }
        let local = diagnostics(scope, source: owner.primaryWindowID, style: windows, paused: true, retry: true)
        XCTAssertNil(
            pane.present(
                from: scope, current: windows, admitted: true, availability: values,
                diagnostics: diagnostics(scope, source: window, style: windows)))
        XCTAssertNotNil(
            pane.present(from: scope, current: windows, admitted: true, availability: values, diagnostics: local))
        owner.protectedAccessChanged()
        XCTAssertNil(
            pane.resolve(
                event(pane, "retry|1"), current: windows, admitted: true, availability: values, diagnostics: local))
        XCTAssertNotNil(
            pane.present(from: scope, current: windows, admitted: true, availability: values, diagnostics: local))
        XCTAssertEqual(
            pane.resolve(
                event(pane, "retry|1"), current: windows, admitted: true, availability: values, diagnostics: local),
            .retryDiagnostics)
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
