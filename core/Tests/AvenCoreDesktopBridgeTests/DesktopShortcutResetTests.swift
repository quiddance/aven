import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopShortcutResetTests: XCTestCase {
    private typealias Shortcuts = DesktopShortcutPresentation
    private typealias Dialog = DesktopShortcutReset
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let query = "New Tab…"
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let sample: Workspace = {
        var model = Workspace()
        model.spaces.append(AvenSpace(name: "Other", profileID: model.profiles[0].id))
        model.setShortcutOverrides([BrowserCommand.closeTab.rawValue: .init(binding: nil)], for: .macOS)
        return model
    }()

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.shortcuts), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func observation(
        _ scope: Navigation.Scope, store: UUID? = nil, revision: UInt64 = 1, model: Workspace? = nil,
        extra: [ShortcutBinding] = [], available: Set<BrowserCommand> = [.newTab, .closeTab]
    ) -> Shortcuts.Mac {
        let key = ShortcutBinding("t", modifiers: ShortcutBinding.command)
        return .init(
            scope: scope, source: store ?? source, revision: revision, workspace: model ?? sample,
            bindings: [.newTab: [key], .closeTab: extra], available: available, display: [key: "⌘T"])
    }

    private func request(_ owner: Shortcuts) -> Data {
        Data("1|\(window)|\(owner.session)|\(owner.revision)|resetAll|confirm".utf8)
    }

    private func reply(_ dialog: Dialog, _ suffix: String) -> Data {
        Data("1|\(dialog.session)|\(suffix)".utf8)
    }

    private func stage(
        _ owner: Shortcuts, _ scope: Navigation.Scope, _ host: Navigation.Host, _ facts: Shortcuts.Mac? = nil
    )
        throws -> Dialog
    {
        XCTAssertNotNil(owner.present(from: scope, current: host, admitted: true, query: query, mac: facts))
        XCTAssertNil(owner.resetConfirmation)
        let bytes = request(owner)
        XCTAssertEqual(owner.resolve(bytes, current: host, admitted: true, query: query, mac: facts), .resetAll)
        XCTAssertNil(owner.resolve(bytes, current: host, admitted: true, query: query, mac: facts))
        return try XCTUnwrap(owner.resetConfirmation)
    }

    func testOneReplyForResetOfFilteredOutOverride() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let shortcuts = Shortcuts(navigation: navigation, macSource: source)
        let current = observation(scope)
        let cases: [(String, Dialog.Effect?)] = [
            ("confirm", .resetAll), ("cancel", .cancel), ("resetAll|confirm", nil), ("cancel|confirm", nil),
            ("confirm\n", nil), ("confirm\0", nil),
        ]
        for (suffix, result) in cases {
            let dialog = try stage(shortcuts, scope, mac, current)
            XCTAssertNotEqual(dialog.session, shortcuts.session)
            let frame = try XCTUnwrap(dialog.present(current: mac, admitted: true, query: query, mac: current))
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: frame) as? NSDictionary,
                [
                    "version": 1, "style": "mac", "session": dialog.session.uuidString, "name": "",
                ])
            func resolve(_ bytes: Data) -> Dialog.Effect? {
                dialog.resolve(bytes, current: mac, admitted: true, query: query, mac: current)
            }
            XCTAssertNil(resolve(Data("1|\(UUID())|confirm".utf8)))
            XCTAssertEqual(resolve(reply(dialog, suffix)), result)
            XCTAssertNil(resolve(reply(dialog, "confirm")))
            XCTAssertNil(resolve(reply(dialog, "cancel")))
            XCTAssertNil(dialog.present(current: mac, admitted: true, query: query, mac: current))
        }
        XCTAssertEqual(sample.shortcutOverrides(for: .macOS)?.count, 1)
        let defaults = observation(scope, model: Workspace())
        XCTAssertNotNil(shortcuts.present(from: scope, current: mac, admitted: true, query: query, mac: defaults))
        XCTAssertNil(shortcuts.resolve(request(shortcuts), current: mac, admitted: true, query: query, mac: defaults))
        XCTAssertNil(shortcuts.resetConfirmation)
    }

    func testChangedSelectionAccessOrHiddenBindingsInvalidatePendingAndVisiblePrompt() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let shortcuts = Shortcuts(navigation: navigation, macSource: source)
        let current = observation(scope)
        let key = ShortcutBinding("w", modifiers: ShortcutBinding.command)
        var changed = sample
        changed.setShortcutOverrides([BrowserCommand.closeTab.rawValue: .init(binding: key)], for: .macOS)
        var switched = sample
        switched.selectedSpaceID = switched.spaces[1].id
        var reassigned = sample
        let other = AvenProfile(name: "Other")
        reassigned.profiles.append(other)
        reassigned.spaces[0].profileID = other.id
        for stale in [
            observation(scope, model: changed), observation(scope, model: switched),
            observation(scope, model: reassigned),
            observation(scope, extra: [key]), observation(scope, available: [.newTab]),
            observation(scope, store: UUID()), observation(scope, revision: 2),
            observation(self.navigation(mac).snapshot.scope),
        ] {
            let pending = try stage(shortcuts, scope, mac, current)
            XCTAssertNil(pending.present(current: mac, admitted: true, query: query, mac: stale))
            XCTAssertNil(pending.present(current: mac, admitted: true, query: query, mac: current))
            let shown = try stage(shortcuts, scope, mac, current)
            XCTAssertNotNil(shown.present(current: mac, admitted: true, query: query, mac: current))
            let confirm = reply(shown, "confirm")
            XCTAssertNil(shown.resolve(confirm, current: mac, admitted: true, query: query, mac: stale))
            XCTAssertNil(shown.resolve(confirm, current: mac, admitted: true, query: query, mac: current))
        }
    }

    func testDenialDismissalOrRefreshCannotReviveOldConfirmation() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let shortcuts = Shortcuts(navigation: navigation, macSource: source)
        let current = observation(scope)
        for step in 0...4 {
            let dialog = try stage(shortcuts, scope, mac, current)
            XCTAssertNotNil(dialog.present(current: mac, admitted: true, query: query, mac: current))
            switch step {
            case 0:
                XCTAssertNil(shortcuts.resolve(Data(), current: mac, admitted: false, query: query, mac: current))
            case 1:
                XCTAssertFalse(dialog.isCurrent(current: mac, admitted: true, query: " " + query, mac: current))
            case 2: shortcuts.retire()
            case 3:
                XCTAssertNotNil(
                    shortcuts.present(from: scope, current: mac, admitted: true, query: query, mac: current))
            default: XCTAssertTrue(navigation.refresh(window: window, host: mac))
            }
            XCTAssertNil(
                dialog.resolve(reply(dialog, "confirm"), current: mac, admitted: true, query: query, mac: current))
        }
    }

    func testWindowsLiveOwnerAndNoWrites() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var model = Workspace()
        model.setShortcutOverrides([BrowserCommand.newTab.rawValue: .init(binding: nil)], for: .windows)
        let bytes = try JSONEncoder().encode(model)
        try bytes.write(to: url)
        var owner: DesktopWorkspace? = try DesktopWorkspace(path: url.path)
        let navigation = navigation(windows)
        let shortcuts = Shortcuts(navigation: navigation, owner: try XCTUnwrap(owner))
        func open() throws -> Dialog {
            let dialog = try stage(shortcuts, navigation.snapshot.scope, windows)
            let frame = try XCTUnwrap(dialog.present(current: windows, admitted: true, query: query))
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: frame) as? NSDictionary,
                [
                    "version": 1, "style": "windows", "session": dialog.session.uuidString, "name": "",
                ])
            return dialog
        }
        func confirm(_ dialog: Dialog) -> Dialog.Effect? {
            dialog.resolve(reply(dialog, "confirm"), current: windows, admitted: true, query: query)
        }
        XCTAssertEqual(confirm(try open()), .resetAll)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(owner?.rawSnapshot?.shortcutOverrides(for: .windows)?.count, 1)
        let revoked = try open()
        owner?.protectedAccessChanged()
        XCTAssertNil(confirm(revoked))
        let closed = try open()
        owner = nil
        XCTAssertNil(confirm(closed))
    }
}
