import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSidebarSettingsTests: XCTestCase {
    private typealias Group = DesktopSidebarSettings
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let both = Group.Availability.windows(canPosition: true, canFullURL: true)

    func testEveryGeneralGroupReservesARevisionOnDenial() throws {
        let navigation = Navigation(window: window, host: mac)
        let scope = navigation.snapshot.scope
        let startup = DesktopStartupSettings(navigation: navigation)
        let sidebar = Group(navigation: navigation, macSource: source)
        let switcher = DesktopTabSwitcherSettings(navigation: navigation, macSource: source)
        for (revision, admitted) in [true, false, false, true].enumerated() {
            let frames = [
                startup.present(
                    from: scope, current: mac, admitted: admitted, availability: .macOS(restore: true, warn: true)),
                sidebar.present(from: scope, current: mac, admitted: admitted, availability: observation(scope)),
                switcher.present(
                    from: scope, current: mac, admitted: admitted,
                    mac: .init(scope: scope, source: source, revision: 1, value: .init())),
            ]
            let expected = UInt64(revision + 1)
            XCTAssertEqual([startup.revision, sidebar.revision, switcher.revision], [expected, expected, expected])
            for frame in frames {
                if admitted {
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(frame)) as? [String: Any])
                    XCTAssertEqual(fields["revision"] as? UInt64, expected)
                } else {
                    XCTAssertNil(frame)
                }
            }
        }
    }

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

    private func observation(
        _ scope: Navigation.Scope, id: UUID? = nil, revision: UInt64 = 7,
        position: SidebarPosition = .right, fullURL: Bool = true
    ) -> Group.Availability {
        .macOS(.init(scope: scope, source: id ?? source, revision: revision, position: position, fullURL: fullURL))
    }

    func testMacScopedFrameAndSingleUse() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = Group(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = observation(scope)
        let data = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, availability: values))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "window": window.uuidString, "session": group.session.uuidString, "version": 1,
                "revision": 1, "position": "right", "fullURL": true,
            ])
        let first = event(group, "position|left")
        XCTAssertEqual(group.resolve(first, current: mac, admitted: true, availability: values), .position(.left))
        XCTAssertNil(group.resolve(first, current: mac, admitted: true, availability: values))
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNil(group.resolve(first, current: mac, admitted: true, availability: values))
        XCTAssertEqual(
            group.resolve(event(group, "fullURL|0"), current: mac, admitted: true, availability: values),
            .fullURL(false))
    }

    func testMacRechecksStoreScopeAndAdmission() {
        let navigation = Navigation(window: window, host: mac)
        let group = Group(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = observation(scope)
        for changed in [
            observation(scope, id: UUID()), observation(scope, revision: 8), observation(scope, position: .left),
            observation(scope, fullURL: false), observation(Navigation(window: window, host: mac).snapshot.scope), both,
        ] {
            XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
            let action = event(group, "position|left")
            XCTAssertNil(group.resolve(action, current: mac, admitted: true, availability: changed))
            XCTAssertNil(group.resolve(action, current: mac, admitted: true, availability: values))
        }
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNil(group.resolve(event(group, "fullURL|0"), current: mac, admitted: false, availability: values))
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertTrue(navigation.perform(.select(.links), from: scope, current: mac, admitted: true))
        XCTAssertNil(group.resolve(event(group, "fullURL|0"), current: mac, admitted: true, availability: values))
        let next = navigation.snapshot.scope
        XCTAssertNil(group.present(from: next, current: mac, admitted: true, availability: observation(next)))
    }

    func testForeignSessionAndSameValueScopeReplacement() {
        let navigation = Navigation(window: window, host: mac)
        let first = Group(navigation: navigation, macSource: source)
        let second = Group(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = observation(scope)
        for group in [first, second] {
            XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        }
        let stale = event(first, "position|left")
        XCTAssertNil(second.resolve(stale, current: mac, admitted: true, availability: values))
        XCTAssertEqual(
            second.resolve(event(second, "position|left"), current: mac, admitted: true, availability: values),
            .position(.left))
        XCTAssertTrue(navigation.refresh(window: window, host: mac))
        XCTAssertNil(first.resolve(stale, current: mac, admitted: true, availability: values))
        XCTAssertNil(first.present(from: navigation.snapshot.scope, current: mac, admitted: true, availability: values))
    }

    func testMalformedNoOpAndRetirement() {
        let navigation = Navigation(window: window, host: mac)
        let group = Group(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = observation(scope)
        for suffix in [
            "position|right", "position|Left", "fullURL|1", "fullURL|00", "fullURL|0\n", "other|0", "",
            String(repeating: "0", count: 129),
        ] {
            XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
            XCTAssertNil(group.resolve(event(group, suffix), current: mac, admitted: true, availability: values))
            XCTAssertNil(group.resolve(event(group, "fullURL|0"), current: mac, admitted: true, availability: values))
        }
        XCTAssertNotNil(group.present(from: scope, current: mac, admitted: true, availability: values))
        group.retire()
        XCTAssertNil(group.resolve(event(group, "fullURL|0"), current: mac, admitted: true, availability: values))
    }
}

extension DesktopSidebarSettingsTests {
    func testWindowsIndependentCapabilitiesAndDefaults() throws {
        let owner = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let navigation = Navigation(window: window, host: windows)
        let group = Group(navigation: navigation, owner: owner)
        func present(_ availability: Group.Availability) -> Data? {
            group.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: availability)
        }
        let position = Group.Availability.windows(canPosition: true, canFullURL: false)
        let address = Group.Availability.windows(canPosition: false, canFullURL: true)
        let before = owner.revision
        let dock = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(position))) as? [String: Any])
        XCTAssertEqual(dock["position"] as? String, "left")
        XCTAssertNil(dock["fullURL"])
        XCTAssertNil(group.resolve(event(group, "fullURL|1"), current: windows, admitted: true, availability: position))
        XCTAssertNotNil(present(position))
        XCTAssertEqual(
            group.resolve(event(group, "position|right"), current: windows, admitted: true, availability: position),
            .position(.right))
        let url = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(address))) as? [String: Any])
        XCTAssertNil(url["position"])
        XCTAssertEqual(url["fullURL"] as? Bool, false)
        XCTAssertEqual(
            group.resolve(event(group, "fullURL|1"), current: windows, admitted: true, availability: address),
            .fullURL(true))
        XCTAssertNotNil(present(both))
        XCTAssertNil(group.resolve(event(group, "fullURL|1"), current: windows, admitted: true, availability: address))
        XCTAssertNotNil(present(both))
        XCTAssertNil(present(.windows(canPosition: false, canFullURL: false)))
        XCTAssertNil(group.resolve(event(group, "fullURL|1"), current: windows, admitted: true, availability: both))
        XCTAssertEqual(owner.revision, before)
    }

    func testWindowsRechecksWorkspaceAndAccess() throws {
        var owner: DesktopWorkspace? = try fixture()
        let navigation = Navigation(window: window, host: windows)
        let group = Group(navigation: navigation, owner: try XCTUnwrap(owner))
        func present() -> Data? {
            group.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: both)
        }
        func change() -> Group.Effect? {
            group.resolve(event(group, "fullURL|1"), current: windows, admitted: true, availability: both)
        }
        XCTAssertNotNil(present())
        owner?.protectedAccessChanged()
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        try owner?.mutate { $0.sidebarPosition = .right }
        XCTAssertNil(change())
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? [String: Any])
        XCTAssertEqual(frame["position"] as? String, "right")
        owner?.visitSnapshot { _ in XCTAssertNil(change()) }
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        owner = nil
        XCTAssertNil(change())
        XCTAssertNil(present())
    }
}
