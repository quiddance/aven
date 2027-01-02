import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopLinksPresentationTests: XCTestCase {
    private typealias Links = DesktopLinksPresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func observation(
        _ scope: Navigation.Scope, source: UUID? = nil, revision: UInt64 = 1,
        preferences: BrowserPreferences = .init(), capabilities: Links.Capabilities = .all, shortcut: String? = "⌘G"
    ) -> Links.Availability {
        .macOS(
            .init(scope: scope, source: source ?? self.source, revision: revision, preferences: preferences),
            capabilities: capabilities, shortcut: shortcut)
    }

    private func event(_ links: Links, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(links.session.uuidString)|\(links.revision)|\(suffix)".utf8)
    }

    func testMacProjectionAndSingleUseActions() throws {
        let navigation = navigation(mac)
        let links = Links(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = observation(scope)
        let data = try XCTUnwrap(links.present(from: scope, current: mac, admitted: true, availability: values))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "version": 1, "window": window.uuidString, "session": links.session.uuidString, "revision": 1,
                "style": "mac", "openGlance": true, "shortcut": "⌘G", "global": false, "modifier": true,
                "external": true, "archive": 6, "hover": "shift", "shift": true, "pinned": true,
            ])
        var actions: [(String, Links.Effect)] = [
            ("openGlance|1", .openGlance), ("global|1", .global(true)), ("modifier|0", .modifier(false)),
            ("external|0", .external(false)), ("shift|0", .shift(false)), ("pinned|0", .pinned(false)),
        ]
        for hours in [0, 1, 12, 24, 168, 720] { actions.append(("archive|\(hours)", .archive(hours))) }
        for modifier in QuickViewHoverModifier.allCases where modifier != .shift {
            actions.append(("hover|\(modifier.rawValue)", .hover(modifier)))
        }
        for (suffix, expected) in actions {
            XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: values))
            let intent = event(links, suffix)
            XCTAssertEqual(links.resolve(intent, current: mac, admitted: true, availability: values), expected)
            XCTAssertNil(links.resolve(intent, current: mac, admitted: true, availability: values))
        }
    }

    func testRoutingRequiresEachEntryPointAndExactAction() throws {
        let navigation = navigation(mac)
        let links = Links(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let routes: [(Links.Capabilities, String, Links.Effect)] = [
            (.websites, "websites", .websites), (.traffic, "traffic", .traffic),
        ]
        for (capability, name, effect) in routes {
            let values = observation(scope, capabilities: capability, shortcut: nil)
            let data = try XCTUnwrap(links.present(from: scope, current: mac, admitted: true, availability: values))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(
                frame,
                [
                    "version": 1, "window": window.uuidString, "session": links.session.uuidString,
                    "revision": links.revision, "style": "mac", name: true,
                ])
            let intent = event(links, "routing|\(name)")
            XCTAssertEqual(links.resolve(intent, current: mac, admitted: true, availability: values), effect)
            XCTAssertNil(links.resolve(intent, current: mac, admitted: true, availability: values))
            for (_, other, _) in routes where other != name {
                XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: values))
                XCTAssertNil(
                    links.resolve(event(links, "routing|\(other)"), current: mac, admitted: true, availability: values))
            }
        }
        let both = observation(scope, capabilities: [.all, .websites, .traffic])
        for suffix in ["websites|1", "traffic|1", "routing|Websites", "routing|traffic|1", "routing|websites\n"] {
            XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: both))
            XCTAssertNil(links.resolve(event(links, suffix), current: mac, admitted: true, availability: both))
        }
        XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: both))
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(links.resolve(event(links, "routing|traffic"), current: mac, admitted: true, availability: both))
    }

    func testInvalidLabelsPreferencesAndIntentGrammar() {
        let navigation = navigation(mac)
        let links = Links(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        func present(_ values: Links.Availability) -> Data? {
            links.present(from: scope, current: mac, admitted: true, availability: values)
        }
        XCTAssertNotNil(present(observation(scope, shortcut: String(repeating: "é", count: 64))))
        for label in ["", "　 ", "⌘\nG", "G\u{7f}", String(repeating: "é", count: 65)] {
            XCTAssertNil(present(observation(scope, shortcut: label)))
        }
        XCTAssertNil(present(observation(scope, capabilities: [.shift])))
        XCTAssertNil(present(observation(scope, capabilities: .init(rawValue: 1 << 10), shortcut: nil)))
        var preferences = BrowserPreferences()
        preferences.glanceArchiveHours = 5
        XCTAssertNil(present(observation(scope, preferences: preferences)))
        let values = observation(scope)
        for suffix in [
            "openGlance|0", "global|0", "modifier|00", "external|0\n", "archive|6", "archive|+1", "archive|01",
            "archive|5", "archive|-1", "hover|shift", "hover|alt", "hover|Off", "shortcut|X", "shift|0|0",
            "routing|websites", "routing|traffic", "pinned|false", "other|1", "", String(repeating: "a", count: 129),
        ] {
            XCTAssertNotNil(present(values))
            XCTAssertNil(links.resolve(event(links, suffix), current: mac, admitted: true, availability: values))
            XCTAssertNil(links.resolve(event(links, "global|1"), current: mac, admitted: true, availability: values))
        }
    }

    func testScopedAdmissionAndFreshStoreEvidence() {
        let navigation = navigation(mac)
        let links = Links(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = observation(scope)
        var changed = BrowserPreferences()
        changed.quickViewShiftClick = false
        for next in [
            observation(scope, source: UUID()), observation(scope, revision: 2),
            observation(scope, preferences: changed), observation(scope, capabilities: [.global]),
            observation(scope, shortcut: nil), observation(self.navigation(mac).snapshot.scope),
            .windows(capabilities: .all, shortcut: nil, canEnableGlobal: false),
        ] {
            XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: values))
            XCTAssertFalse(links.isCurrent(current: mac, admitted: true, availability: next))
            XCTAssertNil(links.resolve(event(links, "global|1"), current: mac, admitted: true, availability: next))
        }
        XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: values))
        let stale = event(links, "global|1")
        XCTAssertNil(links.present(from: scope, current: mac, admitted: false, availability: values))
        XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNil(links.resolve(stale, current: mac, admitted: true, availability: values))
        XCTAssertTrue(links.isCurrent(current: mac, admitted: true, availability: values))
        XCTAssertNil(links.resolve(event(links, "global|1"), current: mac, admitted: false, availability: values))
        XCTAssertNotNil(links.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(links.resolve(event(links, "global|1"), current: mac, admitted: true, availability: values))
        let general = navigation.snapshot.scope
        XCTAssertNil(links.present(from: general, current: mac, admitted: true, availability: observation(general)))
    }

    func testWindowsCapabilitiesAndLiveWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.quickViewHoverModifier = .off
        preferences.quickViewPinnedLinks = false
        workspace.preferences = preferences
        try JSONEncoder().encode(workspace).write(to: file)
        var owner: DesktopWorkspace? = try DesktopWorkspace(path: file.path)
        let navigation = navigation(windows)
        let links = Links(navigation: navigation, owner: try XCTUnwrap(owner))
        let scope = navigation.snapshot.scope
        let gate = Links(navigation: navigation, owner: try XCTUnwrap(owner))
        let routing = Links.Availability.windows(
            capabilities: [.websites, .traffic], shortcut: nil, canEnableGlobal: false)
        func presentRouting() {
            XCTAssertNotNil(gate.present(from: scope, current: windows, admitted: true, availability: routing))
        }
        let original = owner?.revision
        presentRouting()
        XCTAssertEqual(
            gate.resolve(event(gate, "routing|websites"), current: windows, admitted: true, availability: routing),
            .websites)
        presentRouting()
        XCTAssertEqual(
            gate.resolve(event(gate, "routing|traffic"), current: windows, admitted: true, availability: routing),
            .traffic)
        XCTAssertEqual(owner?.revision, original)
        presentRouting()
        let revoked = Links.Availability.windows(capabilities: .traffic, shortcut: nil, canEnableGlobal: false)
        XCTAssertFalse(gate.isCurrent(current: windows, admitted: true, availability: revoked))
        let stale = event(gate, "routing|websites")
        XCTAssertNil(gate.resolve(stale, current: windows, admitted: true, availability: revoked))
        XCTAssertNil(gate.resolve(stale, current: windows, admitted: true, availability: routing))
        presentRouting()
        owner?.protectedAccessChanged()
        XCTAssertNil(
            gate.resolve(event(gate, "routing|traffic"), current: windows, admitted: true, availability: routing))
        let restricted = Links.Availability.windows(capabilities: .global, shortcut: nil, canEnableGlobal: false)
        let restrictedFrame = try XCTUnwrap(
            gate.present(from: scope, current: windows, admitted: true, availability: restricted))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: restrictedFrame) as? NSDictionary)
        XCTAssertEqual(json["globalDisabled"] as? Bool, true)
        XCTAssertNil(gate.resolve(event(gate, "global|1"), current: windows, admitted: true, availability: restricted))
        try owner?.mutate { $0.preferences?.glanceGlobalShortcut = true }
        XCTAssertNotNil(gate.present(from: scope, current: windows, admitted: true, availability: restricted))
        XCTAssertEqual(
            gate.resolve(event(gate, "global|0"), current: windows, admitted: true, availability: restricted),
            .global(false))
        let values = Links.Availability.windows(capabilities: [.hover, .pinned], shortcut: nil, canEnableGlobal: false)
        func present() -> Data? {
            links.present(from: scope, current: windows, admitted: true, availability: values)
        }
        func change(_ suffix: String = "pinned|1") -> Links.Effect? {
            links.resolve(event(links, suffix), current: windows, admitted: true, availability: values)
        }
        let before = owner?.revision
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "version": 1, "window": window.uuidString, "session": links.session.uuidString, "revision": 1,
                "style": "windows", "hover": "off", "pinned": false,
            ])
        XCTAssertEqual(change(), .pinned(true))
        XCTAssertEqual(owner?.revision, before)
        for suffix in ["openGlance|1", "global|1", "archive|24", "shift|0"] {
            XCTAssertNotNil(present())
            XCTAssertNil(change(suffix))
        }
        XCTAssertNil(
            links.present(
                from: scope, current: windows, admitted: true,
                availability: .windows(capabilities: [], shortcut: nil, canEnableGlobal: false)))
        XCTAssertNotNil(present())
        owner?.protectedAccessChanged()
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        try owner?.mutate { $0.sidebarPosition = .right }
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        owner?.visitSnapshot { _ in XCTAssertNil(change()) }
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        owner = nil
        XCTAssertNil(change())
        XCTAssertNil(present())
    }
}
