import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfilePickerTests: XCTestCase {
    private typealias Picker = DesktopProfilePicker
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let generation = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let workspace = Workspace()

    private var selected: Picker.Selection {
        .init(profile: workspace.profiles[0].id, generation: generation)
    }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func facts(
        _ scope: Navigation.Scope, _ sample: Workspace, selection: Picker.Selection? = nil,
        accessible: Set<UUID>? = nil, allowed: Bool = true, revision: UInt64 = 1, store: UUID? = nil
    ) -> Picker.Availability {
        let active = selection ?? selected
        return .macOS(
            .init(
                scope: scope, source: store ?? source, revision: revision, workspace: sample,
                profile: active.profile, accessible: allowed),
            selection: active, accessible: accessible ?? Set(sample.profiles.map(\.id)))
    }

    private func event(_ picker: Picker, _ action: String) -> Data {
        Data("1|\(window.uuidString)|\(picker.session.uuidString)|\(picker.revision)|\(action)".utf8)
    }

    func testSelectionUsesVisibleIdentityAndFreshGenerationWithoutReassigningSpace() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let picker = Picker(navigation: navigation, macSource: source)
        var sample = workspace
        let locked = AvenProfile(name: "Hidden")
        let other = AvenProfile(name: "Personal")
        sample.profiles += [locked, other]
        sample.spaces.append(AvenSpace(name: "Second Space", profileID: selected.profile))
        let visible: Set<UUID> = [selected.profile, other.id]
        let current = facts(scope, sample, accessible: visible)
        let data = try XCTUnwrap(picker.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: data) as? NSDictionary,
            [
                "version": 1, "window": window.uuidString, "session": picker.session.uuidString, "revision": 1,
                "style": "mac", "profiles": ["Personal", "Personal"], "selected": 0, "spaces": 2, "canRemove": true,
            ])
        let action = event(picker, "select|1")
        guard case .select(let next) = picker.resolve(action, current: mac, admitted: true, availability: current)
        else { return XCTFail() }
        XCTAssertEqual(next.profile, other.id)
        XCTAssertNotEqual(next.generation, selected.generation)
        XCTAssertNil(picker.resolve(action, current: mac, admitted: true, availability: current))
        let changed = facts(scope, sample, selection: next, accessible: visible)
        let updated = try XCTUnwrap(picker.present(from: scope, current: mac, admitted: true, availability: changed))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: updated) as? NSDictionary)
        XCTAssertEqual(frame["selected"] as? Int, 1)
        XCTAssertEqual(frame["spaces"] as? Int, 0)
        XCTAssertNil(picker.resolve(action, current: mac, admitted: true, availability: changed))
        guard
            case .select(let back) = picker.resolve(
                event(picker, "select|0"), current: mac, admitted: true, availability: changed)
        else { return XCTFail() }
        XCTAssertEqual(back.profile, selected.profile)
        XCTAssertNotEqual(back.generation, selected.generation)
        XCTAssertTrue(sample.spaces.allSatisfy { $0.profileID == selected.profile })
    }

    func testMenuRequiresCurrentFrameAndConfirmationUsesTotalProfileCount() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let picker = Picker(navigation: navigation, macSource: source)
        var sample = workspace
        sample.profiles.append(AvenProfile(name: "Locked"))
        let current = facts(scope, sample, accessible: [selected.profile])
        let actions: [(String, Picker.Effect)] = [
            ("manage|new", .create(selected)), ("manage|edit", .edit(selected)),
            ("manage|remove", .confirmRemove(selected)),
        ]
        for (suffix, effect) in actions {
            let data = try XCTUnwrap(picker.present(from: scope, current: mac, admitted: true, availability: current))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(frame["profiles"] as? [String], ["Personal"])
            XCTAssertEqual(frame["canRemove"] as? Bool, true)
            let action = event(picker, suffix)
            XCTAssertEqual(picker.resolve(action, current: mac, admitted: true, availability: current), effect)
            XCTAssertNil(picker.resolve(action, current: mac, admitted: true, availability: current))
        }
        let only = facts(scope, workspace)
        let data = try XCTUnwrap(picker.present(from: scope, current: mac, admitted: true, availability: only))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? NSDictionary)?["canRemove"] as? Bool, false)
        XCTAssertNil(picker.resolve(event(picker, "manage|remove"), current: mac, admitted: true, availability: only))
    }

    func testForgedActionsAndStalePermissionsCannotReuseCurrentEnvelope() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let picker = Picker(navigation: navigation, macSource: source)
        var sample = workspace
        let other = AvenProfile(name: "Personal")
        sample.profiles += [other, AvenProfile(name: "Personal")]
        let current = facts(scope, sample)
        func publish() {
            XCTAssertNotNil(picker.present(from: scope, current: mac, admitted: true, availability: current))
        }
        func resolve(_ suffix: String, _ value: Picker.Availability) -> Picker.Effect? {
            picker.resolve(event(picker, suffix), current: mac, admitted: true, availability: value)
        }
        for suffix in [
            "select|0", "select|-1", "select|+1", "select|01", "select|3", "select|1\n",
            "manage|remove|1", "manage|edit\0", "manage|delete", String(repeating: "x", count: 129),
        ] {
            publish()
            XCTAssertNil(resolve(suffix, current))
            XCTAssertNil(resolve("manage|edit", current))
        }
        var reordered = sample
        reordered.profiles.swapAt(1, 2)
        var replaced = sample
        replaced.profiles[1] = AvenProfile(name: "Personal")
        var changed = sample
        changed.spaces.removeAll()
        for stale in [
            facts(scope, reordered), facts(scope, replaced), facts(scope, changed),
            facts(scope, sample, selection: .init(profile: selected.profile, generation: UUID())),
            facts(scope, sample, accessible: [selected.profile]), facts(scope, sample, allowed: false),
            facts(scope, sample, store: UUID()), facts(scope, sample, revision: 2),
            facts(self.navigation(mac).snapshot.scope, sample), .windows(selection: selected),
        ] {
            publish()
            XCTAssertNil(resolve("select|1", stale))
            XCTAssertNil(resolve("manage|edit", current))
        }
        publish()
        XCTAssertFalse(
            picker.isCurrent(current: mac, admitted: true, availability: facts(scope, sample, accessible: [])))
        XCTAssertNil(resolve("manage|edit", current))
        publish()
        XCTAssertNil(picker.resolve(Data(), current: mac, admitted: false, availability: current))
        XCTAssertNil(resolve("manage|edit", current))
        publish()
        XCTAssertTrue(navigation.refresh(window: window, host: mac))
        XCTAssertNil(resolve("manage|new", current))
    }

    func testIdentityLabelAndFrameLimits() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let picker = Picker(navigation: navigation, macSource: source)
        var sample = workspace
        func present(_ granted: Set<UUID>? = nil) -> Data? {
            picker.present(
                from: scope, current: mac, admitted: true, availability: facts(scope, sample, accessible: granted))
        }
        XCTAssertNil(present([]))
        let limit = String(repeating: "é", count: 2048)
        for invalid in ["", " \u{2003}", "x\n", "x\u{7F}", limit + "x"] {
            sample.profiles[0].name = invalid
            XCTAssertNil(present())
        }
        sample.profiles[0].name = limit
        XCTAssertNotNil(present())
        sample.profiles += (1...15).map { _ in AvenProfile(name: limit) }
        XCTAssertNil(present())
        XCTAssertNil(
            picker.resolve(
                event(picker, "manage|edit"), current: mac, admitted: true, availability: facts(scope, sample)))
        sample = workspace
        sample.profiles.append(workspace.profiles[0])
        XCTAssertNil(present())
        sample = workspace
        sample.profiles += (1...255).map { _ in AvenProfile(name: "Test") }
        XCTAssertNotNil(present())
        sample.profiles.append(AvenProfile(name: "Extra"))
        XCTAssertNil(present())
        XCTAssertNotNil(present([selected.profile]))
    }

    func testWindowsProtectionOwnerAndLiveWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let locked = AvenProfile(name: "Locked")
        var owner: DesktopWorkspace? = try settingsProfileFixture(
            workspace, locked: locked, file: directory.appendingPathComponent("workspace.json"))
        let navigation = navigation(windows)
        let scope = navigation.snapshot.scope
        let picker = Picker(navigation: navigation, owner: try XCTUnwrap(owner))
        let current = Picker.Availability.windows(selection: selected)
        func present() -> Data? {
            picker.present(from: scope, current: windows, admitted: true, availability: current)
        }
        func edit() -> Picker.Effect? {
            picker.resolve(event(picker, "manage|edit"), current: windows, admitted: true, availability: current)
        }
        let data = try XCTUnwrap(present())
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: data) as? NSDictionary,
            [
                "version": 1, "window": window.uuidString, "session": picker.session.uuidString, "revision": 1,
                "style": "windows", "profiles": ["Personal"], "selected": 0, "spaces": 1, "canRemove": true,
            ])
        XCTAssertEqual(edit(), .edit(selected))
        XCTAssertNil(
            picker.present(
                from: scope, current: windows, admitted: true,
                availability: .windows(selection: .init(profile: locked.id, generation: UUID()))))
        XCTAssertNotNil(present())
        owner?.protectedAccessChanged()
        XCTAssertNil(edit())
        XCTAssertNotNil(present())
        owner?.visitSnapshot { _ in XCTAssertNil(edit()) }
        XCTAssertNil(edit())
        XCTAssertNotNil(present())
        owner = nil
        XCTAssertNil(edit())
    }
}
