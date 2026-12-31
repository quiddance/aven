import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopGeneralSettingsTests: XCTestCase {
    private typealias General = DesktopGeneralSettings
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)

    private func facts(_ scope: Navigation.Scope, source id: UUID? = nil, warn: Bool = true) -> General.Facts {
        .macOS(
            scope: scope, source: id ?? source, revision: 7, restore: true, warn: warn,
            position: .left, fullURL: false, switcher: .init())
    }

    private func event(_ session: UUID, _ revision: UInt64, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(session.uuidString)|\(revision)|\(suffix)".utf8)
    }

    private func check(_ frame: General.Frame, _ group: General, revision: UInt64) throws {
        let sessions = [group.startupSession, group.sidebarSession, group.switcherSession]
        XCTAssertEqual(Set(sessions).count, 3)
        XCTAssertEqual(group.revision, revision)
        XCTAssertEqual(group.activeRevision, revision)
        XCTAssertEqual(frame.revision, revision)
        for (data, session) in zip([frame.startup, frame.sidebar, frame.switcher], sessions) {
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(fields["window"] as? String, window.uuidString)
            XCTAssertEqual(fields["version"] as? Int, 1)
            XCTAssertEqual(fields["session"] as? String, session.uuidString)
            XCTAssertEqual(fields["revision"] as? UInt64, revision)
        }
    }

    func testMacEffectsConsumeTheWholePresentationAndStaleMessagesDoNot() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        var next = TabSwitcherPreferences()
        next.layout = .gallery
        let actions: [(UUID, String, General.Effect)] = [
            (group.startupSession, "warn|0", .startup(.macWarn(false))),
            (group.sidebarSession, "position|right", .sidebar(.position(.right))),
            (group.switcherSession, "layout|gallery", .macSwitcher(next)),
        ]
        for (index, action) in actions.enumerated() {
            let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
            try check(frame, group, revision: UInt64(index + 1))
            func send(_ id: UUID, _ revision: UInt64, _ suffix: String) throws -> General.Effect? {
                try group.resolve(event(id, revision, suffix), current: mac, admitted: true, facts: current)
            }
            XCTAssertNil(try send(UUID(), frame.revision, action.1))
            XCTAssertNil(try send(action.0, frame.revision - 1, action.1))
            XCTAssertEqual(group.activeRevision, frame.revision)
            XCTAssertEqual(try send(action.0, frame.revision, action.1), action.2)
            XCTAssertNil(group.activeRevision)
            for (id, suffix, _) in actions {
                XCTAssertNil(try send(id, frame.revision, suffix))
            }
        }
    }

    func testMacRejectsChangedEvidenceMalformedAndRetiredRequests() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true, facts: facts(scope, source: UUID())))
        XCTAssertNil(group.present(from: scope, current: mac, admitted: false, facts: current))
        let changes = [
            ("fullURL|1", facts(scope, warn: false), true),
            ("fullURL|1", current, false), ("fullURL|1|", current, true),
            (String(repeating: "x", count: 129), current, true),
        ]
        for (index, change) in changes.enumerated() {
            let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
            try check(frame, group, revision: UInt64(index + 3))
            XCTAssertNil(
                try group.resolve(
                    event(group.sidebarSession, frame.revision, change.0),
                    current: mac, admitted: change.2, facts: change.1))
            XCTAssertNil(group.activeRevision)
            XCTAssertNil(
                try group.resolve(
                    event(group.startupSession, frame.revision, "restore|0"),
                    current: mac, admitted: true, facts: current))
        }
        for refresh in [false, true] {
            let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
            if refresh { navigation.refresh(window: window, host: mac) } else { group.retire() }
            XCTAssertNil(
                try group.resolve(
                    event(group.startupSession, frame.revision, "warn|0"),
                    current: mac, admitted: true, facts: current))
        }
    }

    func testWindowsRecoversFromMissingSidebarAndOnlySwitcherWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = Navigation(window: window, host: windows)
        let group = General(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        let before = owner.revision
        func available(_ position: Bool, _ url: Bool) -> General.Facts {
            .windows(canRestore: false, canWarn: true, canPosition: position, canFullURL: url)
        }
        let current = available(false, true)
        XCTAssertNil(group.present(from: scope, current: windows, admitted: true, facts: available(false, false)))
        let frame = try XCTUnwrap(group.present(from: scope, current: windows, admitted: true, facts: current))
        try check(frame, group, revision: 2)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame.sidebar) as? [String: Any])
        XCTAssertNil(fields["position"])
        XCTAssertEqual(fields["fullURL"] as? Bool, false)
        let change = event(group.switcherSession, frame.revision, "count|7")
        XCTAssertNil(try group.resolve(change, current: windows, admitted: true, facts: available(true, true)))
        XCTAssertNil(try group.resolve(change, current: windows, admitted: true, facts: current))
        XCTAssertEqual(before, owner.revision)
        let fresh = try XCTUnwrap(group.present(from: scope, current: windows, admitted: true, facts: current))
        XCTAssertEqual(
            try group.resolve(
                event(group.switcherSession, fresh.revision, "count|7"),
                current: windows, admitted: true, facts: current), .windowsSwitcherApplied)
        XCTAssertNil(
            try group.resolve(
                event(group.sidebarSession, fresh.revision, "fullURL|1"),
                current: windows, admitted: true, facts: current))
        XCTAssertEqual(
            try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace.preferences?.tabSwitcher.count, .seven)
    }
}
