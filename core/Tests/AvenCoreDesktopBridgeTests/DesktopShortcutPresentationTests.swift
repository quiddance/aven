import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopShortcutPresentationTests: XCTestCase {
    private typealias Shortcuts = DesktopShortcutPresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.shortcuts), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func event(_ shortcuts: Shortcuts, _ suffix: String) -> Data {
        Data("1|\(window)|\(shortcuts.session)|\(shortcuts.revision)|\(suffix)".utf8)
    }

    private func rows(_ data: Data?) throws -> [[String: Any]] {
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
        XCTAssertEqual(Set(frame.keys), ["version", "window", "session", "revision", "style", "customized", "rows"])
        XCTAssertEqual(frame["window"] as? String, window.uuidString)
        let rows = try XCTUnwrap(frame["rows"] as? [[String: Any]])
        for row in rows { XCTAssertEqual(Set(row.keys), ["category", "title", "binding", "detail", "customized"]) }
        return rows
    }

    private func observation(
        _ scope: Navigation.Scope, source: UUID? = nil, revision: UInt64 = 1,
        workspace: Workspace = Workspace(), display: String = "⌘T"
    ) -> Shortcuts.Mac {
        let key = ShortcutBinding("t", modifiers: ShortcutBinding.command)
        return .init(
            scope: scope, source: source ?? self.source, revision: revision, workspace: workspace,
            bindings: [.newTab: [key]], available: [.newTab, .closeTab, .space1, .space2],
            display: [key: display])
    }

    func testMacCatalogUsesHostLayoutAndOmitsProtectedNamesWithoutRenumbering() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let shortcuts = Shortcuts(navigation: navigation, macSource: source)
        var model = Workspace()
        model.spaces[0].name = "Restricted"
        model.spaces[0].protection = .init(method: .password)
        let other = AvenSpace(name: "Visible", profileID: model.profiles[0].id)
        model.spaces.append(other)
        model.selectedSpaceID = other.id
        let sample = observation(scope, workspace: model)
        func present(_ query: String) -> Data? {
            shortcuts.present(from: scope, current: mac, admitted: true, query: query, mac: sample)
        }
        let all = try rows(present(""))
        XCTAssertEqual(all.compactMap { $0["title"] as? String }, ["Close Tab", "New Tab…", "Go to “Visible”"])
        XCTAssertEqual(all.first?["detail"] as? String, "Closes the window after the last open tab.")
        XCTAssertTrue(try rows(present("Restricted")).isEmpty)
        XCTAssertEqual(try rows(present("Tabs & Pins")).count, 2)
        XCTAssertEqual(try rows(present("  ⌘T ")).first?["binding"] as? String, "⌘T")
        XCTAssertEqual(try rows(present("Visible")).count, 1)
        let click = event(shortcuts, "record|0")
        XCTAssertEqual(
            shortcuts.resolve(click, current: mac, admitted: true, query: "Visible", mac: sample), .record(.space2))
        XCTAssertNil(shortcuts.resolve(click, current: mac, admitted: true, query: "Visible", mac: sample))
    }

    func testCurrentSourceQueryLayoutAndNavigationAreRequired() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let shortcuts = Shortcuts(navigation: navigation, macSource: source)
        let sample = observation(scope)
        func present(_ data: Shortcuts.Mac) -> Data? {
            shortcuts.present(from: scope, current: mac, admitted: true, query: "New Tab", mac: data)
        }
        XCTAssertNil(present(observation(scope, source: UUID(), workspace: sample.workspace)))
        for invalid in ["", "\n", "a\0", String(repeating: "x", count: 1 << 20)] {
            XCTAssertNil(present(observation(scope, workspace: sample.workspace, display: invalid)))
        }
        for changed in [
            observation(scope, revision: 2, workspace: sample.workspace),
            observation(scope, workspace: sample.workspace, display: "⌘Y"),
        ] {
            XCTAssertNotNil(present(sample))
            XCTAssertTrue(shortcuts.isCurrent(current: mac, admitted: true, query: "New Tab", mac: sample))
            XCTAssertFalse(shortcuts.isCurrent(current: mac, admitted: true, query: "New Tab", mac: changed))
            XCTAssertFalse(shortcuts.isCurrent(current: mac, admitted: true, query: "New Tab", mac: sample))
        }
        XCTAssertNotNil(present(sample))
        XCTAssertFalse(shortcuts.isCurrent(current: mac, admitted: false, query: "New Tab", mac: sample))
        XCTAssertNotNil(present(sample))
        XCTAssertNil(
            shortcuts.resolve(event(shortcuts, "disable|0"), current: mac, admitted: true, query: "new", mac: sample))
        for invalid in [
            "reset|0", "resetAll|confirm", "record|01", "disable|-1", "record|1", "record|0|", "record|0\0",
        ] {
            XCTAssertNotNil(present(sample))
            XCTAssertNil(
                shortcuts.resolve(
                    event(shortcuts, invalid), current: mac, admitted: true, query: "New Tab", mac: sample))
            XCTAssertNil(
                shortcuts.resolve(
                    event(shortcuts, "record|0"), current: mac, admitted: true, query: "New Tab", mac: sample))
        }
        XCTAssertNotNil(present(sample))
        XCTAssertTrue(navigation.perform(.select(.links), from: scope, current: mac, admitted: true))
        XCTAssertFalse(shortcuts.isCurrent(current: mac, admitted: true, query: "New Tab", mac: sample))
        XCTAssertNil(present(sample))
    }

    func testWindowsChordsOverridesAndScopedResetRequests() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let navigation = navigation(windows)
        let shortcuts = Shortcuts(navigation: navigation, owner: owner)
        func present(_ query: String) -> Data? {
            shortcuts.present(from: navigation.snapshot.scope, current: windows, admitted: true, query: query)
        }
        XCTAssertTrue(try rows(present("Hide Others")).isEmpty)
        XCTAssertTrue(try rows(present("Ctrl+T")).contains { $0["title"] as? String == "New Tab…" })
        let old = event(shortcuts, "disable|0")
        try owner.mutate {
            $0.setShortcutOverrides([BrowserCommand.newTab.rawValue: .init(binding: nil)], for: .windows)
        }
        XCTAssertNil(shortcuts.resolve(old, current: windows, admitted: true, query: "Ctrl+T"))
        let revision = owner.revision
        let actions: [(String, Shortcuts.Effect)] = [
            ("record|0", .record(.newTab)), ("reset|0", .reset(.newTab)), ("disable|0", .disable(.newTab)),
            ("resetAll|confirm", .resetAll),
        ]
        for (suffix, effect) in actions {
            let row = try XCTUnwrap(rows(present("New Tab…")).first)
            XCTAssertEqual(row["binding"] as? String, "")
            XCTAssertEqual(row["customized"] as? Bool, true)
            XCTAssertNil(shortcuts.resolve(old, current: windows, admitted: true, query: "New Tab…"))
            let action = event(shortcuts, suffix)
            XCTAssertEqual(shortcuts.resolve(action, current: windows, admitted: true, query: "New Tab…"), effect)
            XCTAssertNil(shortcuts.resolve(action, current: windows, admitted: true, query: "New Tab…"))
        }
        XCTAssertEqual(owner.revision, revision)
        XCTAssertNotNil(present(""))
        owner.protectedAccessChanged()
        XCTAssertFalse(shortcuts.isCurrent(current: windows, admitted: true, query: ""))
        withExtendedLifetime(owner) {}
    }
}
