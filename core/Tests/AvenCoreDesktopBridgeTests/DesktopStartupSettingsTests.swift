import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopStartupSettingsTests: XCTestCase {
    private typealias Group = DesktopStartupSettings
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let available = Group.Availability.windows(canRestore: true, canWarn: true)
    private let values = Group.Availability.macOS(restore: true, warn: false)

    private func fixture() throws -> DesktopWorkspace {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        return try DesktopWorkspace(path: file.path)
    }

    private func event(_ group: Group, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(group.session.uuidString)|\(group.revision)|\(suffix)".utf8)
    }

    func testMacUsesStoreAndAppStorageObservationsWithoutWorkspace() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = Group(navigation: navigation)
        let scope = navigation.snapshot.scope
        let data = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, availability: values))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(frame["window"] as? String, window.uuidString)
        XCTAssertEqual(frame["session"] as? String, group.session.uuidString)
        XCTAssertEqual(frame["revision"] as? Int, 1)
        XCTAssertEqual(frame["restore"] as? Bool, true)
        XCTAssertEqual(frame["warn"] as? Bool, false)
        let first = event(group, "warn|1")
        XCTAssertEqual(group.resolve(first, current: mac, admitted: true, availability: values), .macWarn(true))
        XCTAssertNil(group.resolve(first, current: mac, admitted: true, availability: values))
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNil(group.resolve(first, current: mac, admitted: true, availability: values))
        XCTAssertEqual(
            group.resolve(event(group, "restore|0"), current: mac, admitted: true, availability: values),
            .macRestore(false))
    }

    func testMacRequiresCurrentValuesAndPaneAdmission() {
        let navigation = Navigation(window: window, host: mac)
        let group = Group(navigation: navigation)
        let scope = navigation.snapshot.scope
        for observation in [
            Group.Availability.macOS(restore: false, warn: false), .macOS(restore: true, warn: true), available,
        ] {
            XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
            let action = event(group, "warn|1")
            XCTAssertNil(group.resolve(action, current: mac, admitted: true, availability: observation))
            XCTAssertNil(group.resolve(action, current: mac, admitted: true, availability: values))
        }
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNil(group.resolve(event(group, "restore|0"), current: mac, admitted: false, availability: values))
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertTrue(navigation.perform(.select(.links), from: scope, current: mac, admitted: true))
        XCTAssertNil(group.resolve(event(group, "warn|1"), current: mac, admitted: true, availability: values))
        XCTAssertNil(group.present(from: navigation.snapshot.scope, current: mac, admitted: true, availability: values))
    }

    func testWindowsReturnsEffectsWithoutMutating() throws {
        let owner = try fixture()
        let navigation = Navigation(window: window, host: windows)
        let group = Group(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        let before = owner.revision
        XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: available))
        XCTAssertEqual(
            group.resolve(event(group, "restore|0"), current: windows, admitted: true, availability: available),
            .windowsRestore(false))
        XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: available))
        XCTAssertEqual(
            group.resolve(event(group, "warn|0"), current: windows, admitted: true, availability: available),
            .windowsWarn(false))
        XCTAssertEqual(owner.revision, before)
        XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: available))
        try owner.mutate { workspace in
            _ = workspace.updateBrowserPreferences { $0.restoreSession = false }
        }
        XCTAssertNil(group.resolve(event(group, "warn|0"), current: windows, admitted: true, availability: available))
    }

    func testUnreadableWindowsValuesAndChangingAvailability() throws {
        let owner = try fixture()
        let navigation = Navigation(window: window, host: windows)
        let group = Group(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        let unavailable = Group.Availability.windows(canRestore: false, canWarn: false)
        let data = try XCTUnwrap(
            group.present(from: scope, current: windows, admitted: true, availability: unavailable))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(frame["restore"] as? Bool, false)
        XCTAssertEqual(frame["warn"] as? Bool, true)
        XCTAssertEqual(frame["canRestore"] as? Bool, false)
        XCTAssertEqual(frame["canWarn"] as? Bool, false)
        XCTAssertNil(
            group.resolve(event(group, "restore|1"), current: windows, admitted: true, availability: unavailable))
        let partial = Group.Availability.windows(canRestore: true, canWarn: false)
        XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: partial))
        XCTAssertNil(group.resolve(event(group, "warn|0"), current: windows, admitted: true, availability: partial))
        XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: partial))
        XCTAssertNil(
            group.resolve(event(group, "restore|0"), current: windows, admitted: true, availability: available))
        XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: partial))
        XCTAssertEqual(
            group.resolve(event(group, "restore|0"), current: windows, admitted: true, availability: partial),
            .windowsRestore(false))
        withExtendedLifetime(owner) {}
    }

    func testMalformedAddressedNoOpAndRetiredInputs() {
        let navigation = Navigation(window: window, host: mac)
        let group = Group(navigation: navigation)
        for change in ["restore|1", "warn|0", "warn|01", "warn|true", "restore|0\n", "other|1", ""] {
            XCTAssertNotNil(
                group.present(from: navigation.snapshot.scope, current: mac, admitted: true, availability: values))
            XCTAssertNil(group.resolve(event(group, change), current: mac, admitted: true, availability: values))
            XCTAssertNil(group.resolve(event(group, "warn|1"), current: mac, admitted: true, availability: values))
        }
        XCTAssertNotNil(
            group.present(from: navigation.snapshot.scope, current: mac, admitted: true, availability: values))
        group.retire()
        XCTAssertNil(group.resolve(event(group, "warn|1"), current: mac, admitted: true, availability: values))
    }
}

extension DesktopStartupSettingsTests {
    func testOnlyOriginalWorkspaceAndAddressedSessionCanResolve() throws {
        let navigation = Navigation(window: window, host: windows)
        var owner: DesktopWorkspace? = try fixture()
        let first = Group(navigation: navigation, owner: owner)
        let second = Group(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        for group in [first, second] {
            XCTAssertNotNil(group.present(from: scope, current: windows, admitted: true, availability: available))
        }
        let change = event(first, "warn|0")
        XCTAssertNil(second.resolve(change, current: windows, admitted: true, availability: available))
        owner?.visitSnapshot { _ in
            XCTAssertNil(first.resolve(change, current: windows, admitted: true, availability: available))
        }
        XCTAssertNil(first.resolve(change, current: windows, admitted: true, availability: available))
        owner = nil
        XCTAssertNil(second.resolve(event(second, "warn|0"), current: windows, admitted: true, availability: available))
        XCTAssertNil(second.present(from: scope, current: windows, admitted: true, availability: available))
    }
}
