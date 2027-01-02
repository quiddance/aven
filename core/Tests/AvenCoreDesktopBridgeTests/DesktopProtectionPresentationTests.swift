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

    private typealias Setup = DesktopSetupBlocking

    func testSetupSwitchesOnlyProposeOneDraftChangeInTheLiveOpening() throws {
        for style in [Setup.Style.mac, .windows] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: [source])
            let pane = Setup(scope: scope)
            var flow = OnboardingFlow()
            XCTAssertTrue(flow.beginPreferences(importOnly: false))
            var draft = BrowserMigrationOptions()
            draft.blockAds = true
            draft.blockTrackers = false
            draft.searchEngine = .bing
            let live = Setup.Source(
                scope: scope, revision: 1, admitted: true,
                page: style == .mac ? .mac(flow.step) : .windows(.blocking, available: true), draft: draft)
            func action(_ suffix: String) -> Data {
                Data("1|\(window)|\(pane.session)|\(pane.revision)|\(suffix)".utf8)
            }
            let bytes = try XCTUnwrap(pane.present(live))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            XCTAssertEqual(
                frame,
                [
                    "window": window.uuidString, "session": pane.session.uuidString, "revision": 1, "version": 1,
                    "ads": true, "trackers": false, "enabled": true, "style": style.rawValue,
                ] as NSDictionary)
            let old = action("setupAds|0")
            XCTAssertNotNil(pane.present(live))
            XCTAssertNil(pane.resolve(old, current: live))
            XCTAssertEqual(pane.resolve(action("setupAds|0"), current: live), .ads(false))
            XCTAssertNil(pane.resolve(action("setupTrackers|1"), current: live))
            XCTAssertNotNil(pane.present(live))
            XCTAssertEqual(pane.resolve(action("setupTrackers|1"), current: live), .trackers(true))
            XCTAssertEqual(live.draft, draft)

            for suffix in ["ads|0", "setupAds|1", "setupTrackers|0", "setupAds|0|extra"] {
                XCTAssertNotNil(pane.present(live))
                XCTAssertNil(pane.resolve(action(suffix), current: live))
                XCTAssertNil(pane.resolve(action("setupAds|0"), current: live))
            }
            var changed = live
            changed.draft.searchEngine = .brave
            var replacement = live
            replacement.scope = .init(window: window, opening: UUID(), style: style, profiles: [source])
            var denied = live
            denied.admitted = false
            var newer = live
            newer.revision += 1
            var away = live
            away.page = style == .mac ? .mac(.search) : .windows(.ready, available: true)
            for stale in [changed, replacement, denied, newer, away] {
                XCTAssertNotNil(pane.present(live))
                XCTAssertNil(pane.resolve(action("setupAds|0"), current: stale))
                XCTAssertNil(pane.resolve(action("setupAds|0"), current: live))
            }
            XCTAssertNil(pane.present(away))
            XCTAssertNil(pane.present(denied))
            XCTAssertNil(pane.present(replacement))
            XCTAssertNotNil(pane.present(live))
            pane.retire()
            XCTAssertNil(pane.resolve(action("setupAds|0"), current: live))
        }
    }

    func testWindowsSetupBlockingCapabilityIsRequiredAtBothReads() throws {
        let scope = Setup.Scope(window: window, opening: UUID(), style: .windows, profiles: [source])
        let pane = Setup(scope: scope)
        var live = Setup.Source(
            scope: scope, revision: 1, admitted: true, page: .windows(.blocking, available: true), draft: .init())
        live.draft.blockAds = true
        var disabled = live
        disabled.page = .windows(.blocking, available: false)
        for (state, enabled) in [(live, true), (disabled, false)] {
            let bytes = try XCTUnwrap(pane.present(state))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertEqual(frame["enabled"] as? Bool, enabled)
            let action = Data("1|\(window)|\(pane.session)|\(pane.revision)|setupAds|0".utf8)
            XCTAssertNil(pane.resolve(action, current: disabled))
            XCTAssertNil(pane.resolve(action, current: live))
        }
    }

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

    func testSiteSubmissionIsScopedSingleUseAndNeverReplacesAnExistingAllowance() throws {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let live = fallback(scope)
        let disabled = fallback(scope, enabled: false)
        func present(_ state: Protection.Availability, include: Bool = true) {
            XCTAssertNotNil(
                pane.present(from: scope, current: mac, admitted: true, availability: state, includeExceptions: include)
            )
        }
        func submit(_ text: String, revision: UInt64? = nil, admitted: Bool = true) -> Protection.SiteValidation? {
            pane.validateSite(
                text, revision: revision ?? pane.revision, current: mac, admitted: admitted, availability: live)
        }
        func resolve(_ suffix: String, _ state: Protection.Availability) -> Protection.Effect? {
            pane.resolve(
                event(pane, suffix), current: mac, admitted: true, availability: state, includeExceptions: true)
        }
        present(live, include: false)
        XCTAssertNil(submit("example.test"))
        present(disabled)
        XCTAssertNil(
            pane.validateSite(
                "example.test", revision: pane.revision, current: mac, admitted: true, availability: disabled))
        present(live)
        XCTAssertNil(submit("example.test", admitted: false))
        for invalid in ["", "a b", "user@example.test", "file:///test", "a\0b", String(repeating: "a", count: 16_385)] {
            XCTAssertEqual(submit(invalid), .invalid)
        }
        XCTAssertEqual(submit("https://PRIVATE.test./ignored"), .ready(1))
        XCTAssertNil(submit("other.test", revision: pane.revision - 1))
        XCTAssertEqual(resolve("siteAdd|1", live), .duplicateException)
        XCTAssertNil(resolve("siteAdd|1", live))
        present(live)
        XCTAssertEqual(submit(" https://Sub.Private.TEST./path?q=secret "), .ready(2))
        XCTAssertEqual(
            resolve("siteAdd|2", live),
            .addException(.init(host: "sub.private.test", allowAds: true, allowTrackers: true)))
        present(live)
        XCTAssertEqual(submit("one.test"), .ready(3))
        XCTAssertEqual(submit("a b"), .invalid)
        XCTAssertNil(resolve("siteAdd|3", live))
        present(live)
        XCTAssertEqual(submit("one.test"), .ready(4))
        XCTAssertEqual(submit("two.test"), .ready(5))
        XCTAssertNil(resolve("siteAdd|4", live))
        XCTAssertNil(resolve("siteAdd|5", live))
        present(live)
        XCTAssertEqual(submit("new.test"), .ready(6))
        XCTAssertNil(resolve("siteAdd|6", fallback(scope, revision: 2)))
        XCTAssertNil(resolve("siteAdd|6", live))
        present(live)
        XCTAssertEqual(submit("new.test"), .ready(7))
        present(live)
        XCTAssertNil(resolve("siteAdd|7", live))
        for (index, suffix) in ["siteAdd|08", "siteAdd|9|", "siteAdd|new.test"].enumerated() {
            present(live)
            XCTAssertEqual(submit("new.test"), .ready(UInt64(8 + index)))
            XCTAssertNil(resolve(suffix, live))
        }
        pane.retire()
        XCTAssertNil(submit("new.test"))
    }

    func testSiteRowsRequireOptInAtBothReadsAndResolveAgainstTheSameRule() throws {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let parent = SiteBlockingException(host: "example.test", allowAds: true)
        let child = SiteBlockingException(host: "sub.example.test", allowTrackers: true)
        func state(_ rules: [SiteBlockingException], enabled: Bool = true) -> Protection.Availability {
            var prefs = BrowserPreferences()
            prefs.contentBlocking.exceptions = rules
            return .macFallback(.init(scope: scope, source: source, revision: 1, preferences: prefs), enabled: enabled)
        }
        let current = state([child, parent])
        func present(_ values: Protection.Availability) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: values, includeExceptions: true)
        }
        func resolve(_ suffix: String, _ values: Protection.Availability) -> Protection.Effect? {
            pane.resolve(
                event(pane, suffix), current: mac, admitted: true, availability: values, includeExceptions: true)
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(current))) as? [String: Any])
        let rules = try XCTUnwrap(object["exceptions"] as? [[String: Any]])
        XCTAssertEqual(rules.compactMap { $0["host"] as? String }, [parent.host, child.host])
        XCTAssertNil(pane.resolve(event(pane, "siteRemove|0"), current: mac, admitted: true, availability: current))
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertNil(resolve("siteRemove|0", current))
        for suffix in [
            "siteRemove|00", "siteRemove|-1", "siteRemove|2", "siteRemove|0|", "siteAds|0|1",
            "siteAds|0|00", "siteTrackers|1|1", "siteTrackers|1|0|", "siteRemove|example.test",
        ] {
            XCTAssertNotNil(present(current))
            XCTAssertNil(resolve(suffix, current))
            XCTAssertNil(resolve("siteRemove|0", current))
        }
        for invalid in [[parent, parent], [.init(host: "EXAMPLE.test", allowAds: true)], [.init(host: parent.host)]] {
            XCTAssertNil(present(state(invalid)))
        }
        let disabled = state([parent], enabled: false)
        XCTAssertNotNil(present(disabled))
        XCTAssertNil(resolve("siteRemove|0", disabled))
        XCTAssertNotNil(present(current))
        XCTAssertNil(resolve("siteAds|0|0", state([child])))
        XCTAssertNotNil(present(current))
        XCTAssertEqual(resolve("siteAds|0|0", current), .exception(.init(host: parent.host)))
        XCTAssertNil(resolve("siteRemove|1", current))
        XCTAssertNotNil(present(current))
        XCTAssertEqual(
            resolve("siteAds|1|1", current), .exception(.init(host: child.host, allowAds: true, allowTrackers: true)))
    }

    func testSiteRowBudgetIncludesPerRowOverhead() throws {
        let navigation = navigation(mac)
        let pane = Protection(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let domain = String(repeating: "." + String(repeating: "a", count: 55), count: 3) + ".net"
        var prefs = BrowserPreferences()
        prefs.contentBlocking.exceptions = (0..<4096).map {
            SiteBlockingException(host: String(format: "%04d", $0) + domain, allowAds: true)
        }
        func present() -> Data? {
            let source = Protection.MacSnapshot(scope: scope, source: self.source, revision: 1, preferences: prefs)
            return pane.present(
                from: scope, current: mac, admitted: true, availability: .macFallback(source, enabled: true),
                includeExceptions: true)
        }
        XCTAssertEqual(prefs.contentBlocking.exceptions[0].host.utf8.count, 176)
        XCTAssertLessThan(try XCTUnwrap(present()).count, 1 << 20)
        let snapshot = Protection.MacSnapshot(scope: scope, source: source, revision: 1, preferences: prefs)
        XCTAssertEqual(
            pane.validateSite(
                "extra.test", revision: pane.revision, current: mac, admitted: true,
                availability: .macFallback(snapshot, enabled: true)), .limit)
        prefs.contentBlocking.exceptions[0].host += "a"
        XCTAssertNil(present())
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

extension DesktopProtectionPresentationTests {
    private typealias Ready = DesktopSetupReady

    func testReadyGrantsBindOpeningAdmissionAndLiveObservation() throws {
        let other = UUID()
        for style in [Setup.Style.mac, .windows] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: [source, other])
            let pane = Ready(scope: scope)
            var progress = OnboardingProgress()
            XCTAssertFalse(progress.advance())
            let live = Ready.Source(
                scope: scope, revision: 1, admitted: true,
                observation: style == .mac
                    ? .mac(
                        progress: progress, tourRequested: false, importOnly: false, pending: true,
                        awaitingChoice: false, reporting: false, failure: nil)
                    : .windows(page: .ready, profile: source))
            func action(_ verb: String) -> Data {
                Data("1|\(window)|\(pane.session)|\(pane.revision)|\(verb)".utf8)
            }
            let bytes = try XCTUnwrap(pane.present(live))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            XCTAssertEqual(
                frame,
                [
                    "window": window.uuidString, "session": pane.session.uuidString, "revision": 1, "version": 1,
                    "style": style.rawValue,
                ] as NSDictionary)
            let old = action("setupReady|tour")
            XCTAssertNotNil(pane.present(live))
            XCTAssertNil(pane.resolve(old, current: live))
            XCTAssertEqual(pane.resolve(action("setupReady|tour"), current: live), .tour)
            XCTAssertNil(pane.resolve(action("setupReady|finish"), current: live))
            XCTAssertNotNil(pane.present(live))
            XCTAssertEqual(pane.resolve(action("setupReady|back"), current: live), style == .mac ? .back : nil)
            XCTAssertNotNil(pane.present(live))
            XCTAssertEqual(pane.resolve(action("setupReady|finish"), current: live), .finish)
            for verb in ["setupReporting|1", "setupNavigation|next", "setupReady|finish|"] {
                XCTAssertNotNil(pane.present(live))
                XCTAssertNil(pane.resolve(action(verb), current: live))
                XCTAssertNil(pane.resolve(action("setupReady|finish"), current: live))
            }
            var denied = live, replaced = live, reopened = live, changed = live
            denied.admitted = false
            replaced.revision += 1
            reopened.scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: scope.profiles)
            changed.observation =
                style == .mac
                ? .mac(
                    progress: progress, tourRequested: false, importOnly: false, pending: true,
                    awaitingChoice: false, reporting: true, failure: nil)
                : .windows(page: .ready, profile: other)
            for stale in [denied, replaced, reopened, changed] {
                XCTAssertNotNil(pane.present(live))
                XCTAssertNil(pane.resolve(action("setupReady|finish"), current: stale))
                XCTAssertNil(pane.resolve(action("setupReady|finish"), current: live))
            }
            XCTAssertNotNil(pane.present(live))
            pane.retire()
            XCTAssertNil(pane.resolve(action("setupReady|finish"), current: live))
            for page in [DesktopOnboarding.Page.closed, .spaces, .saving, .ready] {
                var invalid = live
                invalid.observation = .windows(page: page, profile: page == .ready ? UUID() : source)
                XCTAssertNil(pane.present(invalid))
            }
        }
    }

    func testReadyReportingNeedsPendingFirstRunChoiceAndExactDraft() throws {
        let scope = Setup.Scope(window: window, opening: UUID(), style: .mac, profiles: [source])
        let pane = Ready(scope: scope)
        var progress = OnboardingProgress()
        func read(
            requested: Bool = false, importOnly: Bool = false, pending: Bool = true, awaiting: Bool = true,
            choice: Bool = false, failure: Ready.Failure? = .save
        ) -> Ready.Source {
            Ready.Source(
                scope: scope, revision: 1, admitted: true,
                observation: .mac(
                    progress: progress, tourRequested: requested, importOnly: importOnly,
                    pending: pending, awaitingChoice: awaiting, reporting: choice, failure: failure))
        }
        func action(_ value: Int) -> Data {
            Data("1|\(window)|\(pane.session)|\(pane.revision)|setupReporting|\(value)".utf8)
        }
        XCTAssertNil(pane.present(read()))
        XCTAssertFalse(progress.advance())
        let live = read()
        for invalid in [read(requested: true), read(importOnly: true), read(pending: false)] {
            XCTAssertNil(pane.present(invalid))
        }
        for choice in [true, false] {
            let current = read(choice: choice)
            let bytes = try XCTUnwrap(pane.present(current))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            XCTAssertEqual(frame["reporting"] as? Bool, choice)
            XCTAssertEqual(frame["failure"] as? String, "Couldn’t save setup.")
            XCTAssertEqual(pane.resolve(action(choice ? 0 : 1), current: current), .reporting(!choice))
            XCTAssertNotNil(pane.present(current))
            XCTAssertNil(pane.resolve(action(choice ? 1 : 0), current: current))
        }
        for stale in [read(requested: true), read(awaiting: false), read(choice: true), read(failure: nil)] {
            XCTAssertNotNil(pane.present(live))
            XCTAssertNil(pane.resolve(action(1), current: stale))
            XCTAssertNil(pane.resolve(action(1), current: live))
        }
        progress.back()
        XCTAssertNil(pane.present(read()))
        XCTAssertFalse(progress.advance())
        XCTAssertNotNil(pane.present(read()))
        XCTAssertFalse(progress.advance())
        XCTAssertNil(pane.resolve(action(1), current: read()))
        XCTAssertNil(pane.present(read()))
    }
}

extension DesktopProtectionPresentationTests {
    private typealias Tour = DesktopSetupTour

    func testTourLessonsOnlyProposeVisibleActionsOnce() throws {
        let pages: [DesktopOnboarding.Page] = [.spaces, .pins, .commandBar, .splits, .glance]
        let labels = ["spaces", "pins", "commandBar", "splits", "glance"]
        for (style, replay) in [(Setup.Style.mac, false), (.windows, false), (.windows, true)] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: replay ? [] : [source])
            let pane = Tour(scope: scope)
            var progress = OnboardingProgress()
            func action(_ verb: String) -> Data {
                Data("1|\(window)|\(pane.session)|\(pane.revision)|setupTour|\(verb)".utf8)
            }
            for (index, page) in pages.enumerated() {
                XCTAssertFalse(progress.advance())
                let shortcut = style == .mac && page == .commandBar ? "⌘T" : nil
                let live = Tour.Source(
                    scope: scope, revision: 1, admitted: true,
                    observation: style == .mac
                        ? .mac(
                            progress: progress, tourRequested: true, importOnly: false, pending: true,
                            shortcut: shortcut)
                        : .windows(page: page, profile: replay ? nil : source, replay: replay))
                let bytes = try XCTUnwrap(pane.present(live))
                let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
                var expected: [String: Any] = [
                    "version": 1, "window": window.uuidString, "session": pane.session.uuidString,
                    "revision": pane.revision, "style": style.rawValue, "lesson": labels[index], "replay": replay,
                ]
                expected["shortcut"] = shortcut
                XCTAssertEqual(frame, expected as NSDictionary)
                let previous = action("next")
                let last = style == .windows && page == .glance
                let actions: [(String, Tour.Proposal?)] = [
                    ("back", replay && index == 0 ? nil : .back),
                    ("next", last ? nil : .next), ("finish", last ? .finish : nil),
                    ("skip", last ? nil : .skip), ("next|", nil),
                ]
                for (verb, result) in actions {
                    XCTAssertNotNil(pane.present(live))
                    XCTAssertNil(pane.resolve(previous, current: live))
                    XCTAssertEqual(pane.resolve(action(verb), current: live), result)
                    XCTAssertNil(pane.resolve(action(last ? "finish" : "next"), current: live))
                }
                XCTAssertNotNil(pane.present(live))
                pane.retire()
                XCTAssertNil(pane.resolve(action(last ? "finish" : "next"), current: live))
            }
        }
    }

    func testMacTourSaveFailureIsRedactedAndReplacesTheGrantOnEveryLesson() throws {
        let scope = Setup.Scope(window: window, opening: UUID(), style: .mac, profiles: [source])
        let pane = Tour(scope: scope)
        var progress = OnboardingProgress()
        func read(_ failure: Ready.Failure?) -> Tour.Source {
            Tour.Source(
                scope: scope, revision: 1, admitted: true,
                observation: .mac(
                    progress: progress, tourRequested: true, importOnly: false, pending: true,
                    shortcut: nil, failure: failure))
        }
        func skip() -> Data {
            Data("1|\(window)|\(pane.session)|\(pane.revision)|setupTour|skip".utf8)
        }
        for _ in OnboardingFeature.allCases {
            XCTAssertFalse(progress.advance())
            let normal = read(nil)
            let failed = read(.save)
            for (shown, changed) in [(normal, failed), (failed, normal)] {
                XCTAssertNotNil(pane.present(shown))
                XCTAssertNil(pane.resolve(skip(), current: changed))
                XCTAssertNil(pane.resolve(skip(), current: shown))
            }
            let bytes = try XCTUnwrap(pane.present(failed))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            XCTAssertEqual(frame["failure"] as? String, "Couldn’t save setup.")
            XCTAssertEqual(pane.resolve(skip(), current: failed), .skip)
            XCTAssertNil(pane.resolve(skip(), current: failed))
        }
    }

    func testMacTourRequiresActiveFirstRunLessonAndExactShortcut() {
        let scope = Setup.Scope(window: window, opening: UUID(), style: .mac, profiles: [source])
        let pane = Tour(scope: scope)
        var progress = OnboardingProgress()
        func read(_ shortcut: String? = nil, requested: Bool = true, pending: Bool = true, importOnly: Bool = false)
            -> Tour.Source
        {
            Tour.Source(
                scope: scope, revision: 1, admitted: true,
                observation: .mac(
                    progress: progress, tourRequested: requested, importOnly: importOnly,
                    pending: pending, shortcut: shortcut))
        }
        XCTAssertNil(pane.present(read()))
        XCTAssertFalse(progress.advance())
        XCTAssertNil(pane.present(read("⌘T")))
        XCTAssertNil(pane.present(read(requested: false)))
        XCTAssertNil(pane.present(read(pending: false)))
        XCTAssertNil(pane.present(read(importOnly: true)))
        XCTAssertFalse(progress.advance())
        XCTAssertFalse(progress.advance())
        XCTAssertNotNil(pane.present(read()))
        XCTAssertNotNil(pane.present(read(String(repeating: "é", count: 128))))
        for bad in ["", "  ", "a\n", "a\u{2028}", "a\u{2029}", String(repeating: "é", count: 129)] {
            XCTAssertNil(pane.present(read(bad)))
        }
        let live = read("⌘é")
        let equivalent = read("⌘e\u{301}")
        XCTAssertFalse(progress.advance())
        for stale in [equivalent, read()] {
            XCTAssertNotNil(pane.present(live))
            let next = Data("1|\(window)|\(pane.session)|\(pane.revision)|setupTour|next".utf8)
            XCTAssertNil(pane.resolve(next, current: stale))
            XCTAssertNil(pane.resolve(next, current: live))
        }
        XCTAssertFalse(progress.advance())
        XCTAssertFalse(progress.advance())
        XCTAssertNil(pane.present(read()))
    }

    func testWindowsTourRejectsChangedGrantsAndMixedReplay() {
        let other = UUID()
        for replay in [true, false] {
            let scope = Setup.Scope(
                window: window, opening: UUID(), style: .windows, profiles: replay ? [] : [source, other])
            let pane = Tour(scope: scope)
            let live = Tour.Source(
                scope: scope, revision: 1, admitted: true,
                observation: .windows(page: .pins, profile: replay ? nil : source, replay: replay))
            var denied = live, replaced = live, reopened = live
            denied.admitted = false
            replaced.revision += 1
            reopened.scope = Setup.Scope(window: window, opening: UUID(), style: .windows, profiles: scope.profiles)
            var stale = [denied, replaced, reopened]
            for observation in [
                Tour.Observation.windows(page: .spaces, profile: replay ? nil : source, replay: replay),
                .windows(page: .pins, profile: other, replay: replay),
                .windows(page: .pins, profile: replay ? source : nil, replay: !replay),
            ] {
                var changed = live
                changed.observation = observation
                stale.append(changed)
            }
            for changed in stale {
                XCTAssertNotNil(pane.present(live))
                let next = Data("1|\(window)|\(pane.session)|\(pane.revision)|setupTour|next".utf8)
                XCTAssertNil(pane.resolve(next, current: changed))
                XCTAssertNil(pane.resolve(next, current: live))
            }
            for observation in [
                Tour.Observation.windows(page: .ready, profile: replay ? nil : source, replay: replay),
                .windows(page: .pins, profile: UUID(), replay: replay),
                .windows(page: .pins, profile: nil, replay: false),
                .windows(page: .pins, profile: source, replay: true),
            ] {
                var invalid = live
                invalid.observation = observation
                XCTAssertNil(pane.present(invalid))
            }
        }
    }
}
