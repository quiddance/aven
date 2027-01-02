import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopAutofillPresentationTests: XCTestCase {
    private typealias Autofill = DesktopAutofillPresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let workspace = Workspace()
    private let generation = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private var selected: Autofill.Selection {
        .init(profile: workspace.profiles[0].id, generation: generation)
    }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.autofill), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func engine(
        _ settings: [String: Any], selection: Autofill.Selection? = nil,
        revision: UInt64 = 9, hasEngine: Bool = true, pending: Bool = false, canOpenPages: Bool = false
    ) -> Autofill.Engine {
        .init(
            selection: selection ?? selected, revision: revision, preferences: .init(settings),
            hasEngine: hasEngine, pending: pending, canOpenPages: canOpenPages)
    }

    private func observation(
        _ scope: Navigation.Scope, _ facts: Autofill.Engine, selection: Autofill.Selection? = nil,
        accessible: Bool = true, revision: UInt64 = 1
    ) -> Autofill.Availability {
        .macOS(
            .init(
                scope: scope, source: source, revision: revision, workspace: workspace, profile: selected.profile,
                accessible: accessible),
            selection: selection ?? selected, engine: facts)
    }

    private func event(_ pane: Autofill, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(pane.session.uuidString)|\(pane.revision)|\(suffix)".utf8)
    }

    func testFiveSwitchesAndTypedSingleUseEffects() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Autofill(navigation: navigation, macSource: source)
        let facts = engine([
            "passwordSuggestions": true, "offerToSavePasswords": false, "automaticSignIn": true,
            "fillAddresses": false, "fillPaymentMethods": true, "otherSetting": true,
        ])
        let values = observation(scope, facts)
        func present() -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: values)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        let on = ["checked": true, "enabled": true]
        let off = ["checked": false, "enabled": true]
        XCTAssertEqual(
            frame,
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1, "revision": 1,
                "style": "mac", "managers": false, "passwordSuggestions": on, "offerToSavePasswords": off,
                "automaticSignIn": on,
                "fillAddresses": off, "fillPaymentMethods": on,
            ])
        let target = Autofill.Target(selection: selected, engineRevision: 9)
        let actions: [(String, Autofill.Field, Bool)] = [
            ("passwordSuggestions|0", .passwordSuggestions, false),
            ("offerToSavePasswords|1", .offerToSavePasswords, true),
            ("automaticSignIn|0", .automaticSignIn, false),
            ("fillAddresses|1", .fillAddresses, true),
            ("fillPaymentMethods|0", .fillPaymentMethods, false),
        ]
        for (suffix, field, next) in actions {
            XCTAssertNotNil(present())
            let action = event(pane, suffix)
            XCTAssertEqual(
                pane.resolve(action, current: mac, admitted: true, availability: values), .set(target, field, next))
            XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: values))
        }
        for suffix in [
            "otherSetting|0", "fillAddresses|0", "fillAddresses|01", "fillAddresses|1\n",
            "fillAddresses|1|0", "fillAddresses|true", "page|passwords", "passwordSuggestions|1",
        ] {
            XCTAssertNotNil(present())
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: values))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: values))
        }
    }

    private func checkManagers(
        _ pane: Autofill, scope: Navigation.Scope, host: Navigation.Host, values: Autofill.Availability
    ) throws {
        let target = Autofill.Target(selection: selected, engineRevision: 9)
        let pages: [(String, DesktopProfileSettingsPage)] = [
            ("page|passwords", .passwords), ("page|addresses", .addresses), ("page|payments", .payments),
        ]
        for (suffix, page) in pages {
            let data = try XCTUnwrap(pane.present(from: scope, current: host, admitted: true, availability: values))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(frame["managers"] as? Bool, true)
            let action = event(pane, suffix)
            XCTAssertEqual(
                pane.resolve(action, current: host, admitted: true, availability: values), .page(target, page))
            XCTAssertNil(pane.resolve(action, current: host, admitted: true, availability: values))
        }
    }

    func testManagersWithoutSwitchesAndExactDestinationAllowlist() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Autofill(navigation: navigation, macSource: source)
        let values = observation(scope, engine([:], canOpenPages: true))
        func present() -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: values)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1, "revision": 1,
                "style": "mac", "managers": true,
            ])
        let previous = event(pane, "page|addresses")
        XCTAssertNotNil(present())
        XCTAssertNil(pane.resolve(previous, current: mac, admitted: true, availability: values))
        XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: values))
        try checkManagers(pane, scope: scope, host: mac, values: values)
        for suffix in [
            "page|privacy", "page|clearData", "page|chrome://settings/payments", "page|passwords|1",
            "page|payments\n", "page|Addresses", "page|addresses\0", "payments",
        ] {
            XCTAssertNotNil(present())
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: values))
            XCTAssertNil(pane.resolve(event(pane, "page|payments"), current: mac, admitted: true, availability: values))
        }
    }

    func testManagerCapabilityAndAccessRecheckedAtDelivery() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Autofill(navigation: navigation, macSource: source)
        let settings = ["fillAddresses": false]
        let facts = engine(settings, canOpenPages: true)
        let values = observation(scope, facts)
        let returned = Autofill.Selection(profile: selected.profile, generation: UUID())
        let refreshed = engine(settings, selection: returned, canOpenPages: true)
        for changed in [
            observation(scope, engine(settings)),
            observation(scope, engine(settings, pending: true, canOpenPages: true)),
            observation(scope, engine(settings, revision: 10, canOpenPages: true)),
            observation(scope, facts, accessible: false), observation(scope, refreshed, selection: returned),
        ] {
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
            let action = event(pane, "page|addresses")
            XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: changed))
            XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: values))
        }
        for blocked in [
            engine(settings), engine([:], pending: true, canOpenPages: true),
            engine(settings, hasEngine: false, canOpenPages: true),
        ] {
            let unavailable = observation(scope, blocked)
            let data = try XCTUnwrap(pane.present(from: scope, current: mac, admitted: true, availability: unavailable))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(frame["managers"] as? Bool, blocked.hasEngine ? false : nil)
            XCTAssertNil(
                pane.resolve(event(pane, "page|addresses"), current: mac, admitted: true, availability: unavailable))
        }
    }

    func testUnavailableManagedPendingAndStandalonePreferences() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Autofill(navigation: navigation, macSource: source)
        func present(_ facts: Autofill.Engine) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: observation(scope, facts))
        }
        let invalid = engine(["ignored": true, "fillAddresses": "yes"])
        let data = try XCTUnwrap(present(invalid))
        let unavailable = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertNil(unavailable["fillAddresses"])
        XCTAssertEqual(unavailable["managers"] as? Bool, false)
        XCTAssertNil(present(engine(["automaticSignIn": true], hasEngine: false)))
        let managed = engine([
            "fillAddresses": true, "managedAutofillSettings": ["fillAddresses"],
        ])
        let pending = engine(["fillAddresses": true], pending: true)
        for facts in [managed, pending] {
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(facts))) as? NSDictionary)
            XCTAssertEqual(frame["fillAddresses"] as? [String: Bool], ["checked": true, "enabled": false])
            XCTAssertNil(frame["automaticSignIn"])
            XCTAssertNil(
                pane.resolve(
                    event(pane, "fillAddresses|0"), current: mac, admitted: true,
                    availability: observation(scope, facts)))
        }
        let standalone = engine(ProfileAutofillPreferences().standalone, hasEngine: false)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(standalone))) as? NSDictionary)
        XCTAssertNil(frame["automaticSignIn"])
        XCTAssertEqual(frame["fillPaymentMethods"] as? [String: Bool], ["checked": false, "enabled": true])
        XCTAssertNil(
            pane.resolve(
                event(pane, "automaticSignIn|1"), current: mac, admitted: true,
                availability: observation(scope, standalone)))
    }

    func testFreshGenerationAccessAndPolicyRequiredEvenAfterReturn() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Autofill(navigation: navigation, macSource: source)
        let settings = ["fillAddresses": true]
        let facts = engine(settings)
        let current = observation(scope, facts)
        let returned = Autofill.Selection(profile: selected.profile, generation: UUID())
        let refreshed = engine(settings, selection: returned)
        for next in [
            observation(scope, refreshed), observation(scope, refreshed, selection: returned),
            observation(scope, facts, accessible: false), observation(scope, facts, revision: 2),
            observation(scope, engine(settings, revision: 10)), observation(scope, engine(settings, pending: true)),
            observation(scope, engine(settings, hasEngine: false)),
            observation(scope, engine(["fillAddresses": true, "managedAutofillSettings": ["fillAddresses"]])),
        ] {
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: next))
            XCTAssertNil(pane.resolve(event(pane, "fillAddresses|0"), current: mac, admitted: true, availability: next))
        }
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertTrue(navigation.perform(.select(.profiles), from: scope, current: mac, admitted: true))
        XCTAssertNil(pane.resolve(event(pane, "fillAddresses|0"), current: mac, admitted: true, availability: current))
        let profiles = navigation.snapshot.scope
        XCTAssertNil(
            pane.present(from: profiles, current: mac, admitted: true, availability: observation(profiles, facts)))
    }

    func testWindowsProfileAccessAndWorkspaceLifetime() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let locked = AvenProfile(name: "Locked")
        var owner: DesktopWorkspace? = try settingsProfileFixture(workspace, locked: locked, file: file)
        let navigation = navigation(windows)
        let pane = Autofill(navigation: navigation, owner: try XCTUnwrap(owner))
        let settings = ["fillPaymentMethods": false]
        func present(_ facts: Autofill.Engine) -> Data? {
            pane.present(
                from: navigation.snapshot.scope, current: windows, admitted: true,
                availability: .windows(selection: facts.selection, engine: facts))
        }
        let managers = engine(
            ["fillPaymentMethods": false, "managedAutofillSettings": ["fillPaymentMethods"]], canOpenPages: true)
        let values = Autofill.Availability.windows(selection: selected, engine: managers)
        try checkManagers(pane, scope: navigation.snapshot.scope, host: windows, values: values)
        XCTAssertNotNil(present(managers))
        owner?.protectedAccessChanged()
        XCTAssertNil(pane.resolve(event(pane, "page|payments"), current: windows, admitted: true, availability: values))
        let facts = engine(settings)
        func change() -> Autofill.Effect? {
            pane.resolve(
                event(pane, "fillPaymentMethods|1"), current: windows, admitted: true,
                availability: .windows(selection: selected, engine: facts))
        }
        XCTAssertNil(present(engine(settings, selection: .init(profile: locked.id, generation: UUID()))))
        XCTAssertNil(present(engine(settings, hasEngine: false)))
        let loading = engine([:], pending: true)
        let disabled = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(loading))) as? NSDictionary)
        XCTAssertEqual(disabled["managers"] as? Bool, false)
        XCTAssertNil(
            pane.resolve(
                event(pane, "page|passwords"), current: windows, admitted: true,
                availability: .windows(selection: selected, engine: loading)))
        let before = owner?.revision
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(facts))) as? NSDictionary)
        XCTAssertEqual(frame["style"] as? String, "windows")
        XCTAssertEqual(change(), .set(.init(selection: selected, engineRevision: 9), .fillPaymentMethods, true))
        XCTAssertEqual(before, owner?.revision)
        XCTAssertNotNil(present(facts))
        owner?.protectedAccessChanged()
        XCTAssertNil(change())
        XCTAssertNotNil(present(facts))
        owner = nil
        XCTAssertNil(change())
    }
}
