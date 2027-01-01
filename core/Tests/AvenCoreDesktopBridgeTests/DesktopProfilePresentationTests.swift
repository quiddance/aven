import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfilePresentationTests: XCTestCase {
    private typealias Profiles = DesktopProfilePresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let workspace = Workspace()
    private let generation = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private var selected: Profiles.Selection {
        .init(profile: workspace.profiles[0].id, generation: generation)
    }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func observation(
        _ scope: Navigation.Scope, store: UUID? = nil, revision: UInt64 = 1, profile: UUID? = nil,
        accessible: Bool = true, selection: Profiles.Selection? = nil, engine: Profiles.Selection? = nil,
        engineRevision: UInt64 = 1, ask: Bool? = false, folder: String? = "Downloads", pages: Bool = true
    ) -> Profiles.Availability {
        let active = selection ?? selected
        return .macOS(
            .init(
                scope: scope, source: store ?? source, revision: revision, workspace: workspace,
                profile: profile ?? active.profile, accessible: accessible),
            selection: active,
            engine: .init(
                selection: engine ?? active, revision: engineRevision, ask: ask, folder: folder, pages: pages))
    }

    private func event(_ pane: Profiles, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(pane.session.uuidString)|\(pane.revision)|\(suffix)".utf8)
    }

    func testOnlyApprovedFieldsAndTypedEffects() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = observation(scope)
        func present() -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: current)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1, "revision": 1,
                "style": "mac", "ask": false, "folder": "Downloads", "pages": true,
            ])
        let target = Profiles.Target(selection: selected, engineRevision: 1)
        let actions: [(String, Profiles.Effect)] = [
            ("ask|1", .ask(target, true)), ("folder|choose", .chooseFolder(target)),
            ("page|privacy", .page(target, .privacy)), ("page|cookies", .page(target, .cookies)),
            ("page|passwords", .page(target, .passwords)), ("page|payments", .page(target, .payments)),
            ("page|notifications", .page(target, .notifications)), ("page|clearData", .page(target, .clearData)),
        ]
        for (suffix, effect) in actions {
            XCTAssertNotNil(present())
            let intent = event(pane, suffix)
            XCTAssertEqual(pane.resolve(intent, current: mac, admitted: true, availability: current), effect)
            XCTAssertNil(pane.resolve(intent, current: mac, admitted: true, availability: current))
        }
        for suffix in [
            "ask|0", "ask|01", "page|clearData\n", "page|settings", "page|search", "page|extensions",
            "page|chrome://settings/privacy", "folder|/tmp", "folder|choose|1", String(repeating: "x", count: 129),
        ] {
            XCTAssertNotNil(present())
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: current))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: current))
        }
    }

    func testRejectUnsafeLabelsAndUnavailableControls() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        func present(_ facts: Profiles.Availability) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: facts)
        }
        for label in [
            "", "   ", ".", "..", "/tmp/private", "C:\\files", "file:secret", "x\n", "x\u{7f}",
            String(repeating: "é", count: 128), selected.profile.uuidString,
        ] {
            XCTAssertNil(present(observation(scope, folder: label)))
        }
        XCTAssertNotNil(present(observation(scope, folder: String(repeating: "a", count: 255))))
        XCTAssertNil(present(observation(scope, ask: nil, folder: nil, pages: false)))
        let folder = observation(scope, ask: nil, folder: "Choose…", pages: false)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(folder))) as? NSDictionary)
        XCTAssertNil(frame["ask"])
        XCTAssertNil(frame["pages"])
        XCTAssertEqual(frame["folder"] as? String, "Choose…")
        for suffix in ["ask|1", "page|privacy"] {
            XCTAssertNotNil(present(folder))
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: folder))
        }
    }

    func testStoreAndEngineMustStillMatchTheSelection() {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = observation(scope)
        let returned = Profiles.Selection(profile: selected.profile, generation: UUID())
        let deleted = Profiles.Selection(profile: UUID(), generation: UUID())
        let invalid = [
            observation(scope, store: UUID()), observation(scope, accessible: false),
            observation(scope, profile: UUID()), observation(scope, selection: deleted),
            observation(scope, engine: returned), observation(self.navigation(mac).snapshot.scope),
        ]
        for facts in invalid {
            XCTAssertNil(pane.present(from: scope, current: mac, admitted: true, availability: facts))
        }
        for facts in invalid + [
            observation(scope, revision: 2), observation(scope, selection: returned),
            observation(scope, engineRevision: 2), observation(scope, ask: true),
            observation(scope, folder: "Other"), observation(scope, pages: false),
        ] {
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertNil(pane.resolve(event(pane, "folder|choose"), current: mac, admitted: true, availability: facts))
        }
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
        let action = event(pane, "ask|1")
        XCTAssertNil(pane.resolve(action, current: mac, admitted: false, availability: current))
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: current))
        XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: current))
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(pane.resolve(event(pane, "ask|1"), current: mac, admitted: true, availability: current))
    }

    func testWindowsHeaderSelectionAndProtectedAccess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var seed = workspace
        let other = AvenProfile(name: "Other")
        let locked = AvenProfile(name: "Locked")
        seed.version = 2
        seed.profiles += [other, locked]
        var space = AvenSpace(name: "Private", profileID: locked.id)
        space.protection = .init(method: .password)
        seed.spaces.append(space)
        try JSONEncoder().encode(seed).write(to: file)
        var owner: DesktopWorkspace? = try DesktopWorkspace(path: file.path, supportsProtection: true)
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: try XCTUnwrap(owner))
        func facts(_ profile: UUID) -> Profiles.Availability {
            let selection = Profiles.Selection(profile: profile, generation: UUID())
            return .windows(
                selection: selection,
                engine: .init(selection: selection, revision: 1, ask: true, folder: nil, pages: true))
        }
        let current = facts(other.id)
        func present(_ values: Profiles.Availability) -> Data? {
            pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: values)
        }
        func resolve(_ values: Profiles.Availability) -> Profiles.Effect? {
            pane.resolve(event(pane, "ask|0"), current: windows, admitted: true, availability: values)
        }
        XCTAssertNil(present(facts(locked.id)))
        XCTAssertNil(present(facts(UUID())))
        let before = owner?.revision
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(current))) as? NSDictionary)
        XCTAssertEqual(frame["style"] as? String, "windows")
        XCTAssertNil(frame["folder"])
        guard case .windows(let selection, _) = current else { return XCTFail() }
        XCTAssertEqual(selection.profile, other.id)
        XCTAssertEqual(resolve(current), .ask(.init(selection: selection, engineRevision: 1), false))
        XCTAssertEqual(owner?.revision, before)
        XCTAssertNotNil(present(current))
        XCTAssertNil(resolve(facts(selected.profile)))
        XCTAssertNotNil(present(current))
        XCTAssertNil(resolve(facts(other.id)))
        XCTAssertNotNil(present(current))
        owner?.protectedAccessChanged()
        XCTAssertNil(resolve(current))
        XCTAssertNotNil(present(current))
        owner?.visitSnapshot { _ in XCTAssertNil(resolve(current)) }
        XCTAssertNil(resolve(current))
        XCTAssertNotNil(present(current))
        owner = nil
        XCTAssertNil(resolve(current))
    }

    func testWindowsWorkspaceRevisionInvalidatesAction() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: owner)
        let facts = Profiles.Availability.windows(
            selection: selected,
            engine: .init(selection: selected, revision: 1, ask: true, folder: nil, pages: true))
        XCTAssertNotNil(
            pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: facts))
        let action = event(pane, "ask|0")
        try owner.mutate { $0.sidebarPosition = .right }
        XCTAssertNil(pane.resolve(action, current: windows, admitted: true, availability: facts))
    }
}
