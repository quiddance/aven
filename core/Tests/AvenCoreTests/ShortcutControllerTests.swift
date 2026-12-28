import AvenCore
import Foundation
import XCTest

final class ShortcutControllerTests: XCTestCase {
    func testLegacyRussianFindOwnsTheKeyBeforeCloseTabAndNewCaptures() throws {
        let control: UInt = 1 << 18
        let saved = [
            "find": ShortcutOverride(binding: .init("ц", modifiers: control)),
            "reload": ShortcutOverride(binding: nil),
        ]
        var effective = try XCTUnwrap(
            ShortcutController.resolvingLegacyKeys(in: saved) { $0 == "ц" ? "w" : nil })
        let key = ShortcutBinding("w", modifiers: control)
        for scope in [ShortcutScope.regular, .privateWindow] {
            let resolver = ShortcutController(platform: .windows, scope: scope, overrides: effective)
            XCTAssertEqual(resolver.command(matching: key), .find)
            XCTAssertEqual(resolver.bindings[.closeTab], [])
            XCTAssertEqual(resolver.bindings[.reload], [])
        }
        XCTAssertEqual(saved["find"]?.binding?.key, "ц")
        effective["addSplit"] = ShortcutOverride(binding: key)
        XCTAssertThrowsError(try ShortcutController.validate(effective, platform: .windows, changing: .addSplit)) {
            XCTAssertEqual($0 as? ShortcutError, .conflict(.find))
        }
    }

    func testMobileActionsCannotClaimDesktopBindings() {
        for platform in ShortcutPlatform.allCases {
            let binding = ShortcutBinding("t", modifiers: platform == .macOS ? 1 << 20 : 1 << 18)
            for action in [BrowserCommand.moveTabUp, .moveTabDown, .focusBrowserToolbar, .openRecentTab] {
                let control = ShortcutController(
                    platform: platform, overrides: [action.rawValue: .init(binding: binding)])
                XCTAssertEqual(control.command(matching: binding), .newTab)
            }
        }
    }

    func testPlatformDefaultsResolveToTheSameAction() {
        for platform in ShortcutPlatform.allCases {
            let control = ShortcutController(platform: platform)
            let modifiers: UInt = platform == .macOS ? 1 << 20 : 1 << 18
            XCTAssertEqual(control.command(matching: .init("t", modifiers: modifiers)), .newTab)
            XCTAssertEqual(control.command(matching: .init("=", modifiers: modifiers)), .zoomIn)
            XCTAssertEqual(control.command(matching: .init("0", modifiers: modifiers)), .resetZoom)
            XCTAssertEqual(
                control.command(matching: .init("=", modifiers: (1 << 18) | (1 << 17))), .addSplit)
        }
    }

    func testFocusedWindowsFolioBindingsRespectAliasesOverridesAndDisabledCommands() {
        let control = ShortcutBinding.control
        let shifted = control | ShortcutBinding.shift
        let defaults = FolioShortcuts(ShortcutController(platform: .windows))
        XCTAssertEqual(defaults.action(for: .init("g", modifiers: 0)), .snap)
        XCTAssertEqual(defaults.action(for: .init("g", modifiers: control)), .group)
        XCTAssertEqual(defaults.action(for: .init("g", modifiers: shifted)), .ungroup)
        XCTAssertEqual(defaults.action(for: .init("\u{8}", modifiers: 0)), .delete)
        XCTAssertEqual(defaults.action(for: .init("\u{f728}", modifiers: 0)), .delete)
        XCTAssertEqual(defaults.action(for: .init("y", modifiers: control)), .redo)
        XCTAssertEqual(defaults.action(for: .init("z", modifiers: shifted)), .redo)
        let custom = ShortcutBinding("j", modifiers: ShortcutBinding.option)
        let overrides = ["redo": ShortcutOverride(binding: custom), "resetZoom": ShortcutOverride(binding: nil)]
        let edited = FolioShortcuts(ShortcutController(platform: .windows, overrides: overrides))
        XCTAssertEqual(edited.action(for: custom), .redo)
        XCTAssertNil(edited.action(for: .init("y", modifiers: control)))
        XCTAssertNil(edited.action(for: .init("z", modifiers: shifted)))
        XCTAssertNil(edited.action(for: .init("0", modifiers: control)))
        XCTAssertEqual(edited.action(for: .init("z", modifiers: control)), .undo)
    }

    func testOverrideReplacesDefaultsAndDisableSurvivesRestart() throws {
        var workspace = Workspace()
        let custom = ShortcutBinding("j", modifiers: 1 << 19)
        workspace.setShortcutOverrides(
            ["newTab": .init(binding: custom), "zoomIn": .init(binding: nil)], for: .windows)
        workspace.setShortcutOverrides(["newTab": .init(binding: .init("b", modifiers: 1 << 20))], for: .macOS)
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        XCTAssertEqual(restored, workspace)
        let windows = ShortcutController(platform: .windows, overrides: restored.shortcutOverrides(for: .windows))
        XCTAssertEqual(windows.command(matching: custom), .newTab)
        XCTAssertNil(windows.command(matching: .init("t", modifiers: 1 << 18)))
        XCTAssertNil(windows.command(matching: .init("=", modifiers: 1 << 18)))
        XCTAssertEqual(restored.shortcutOverrides(for: .macOS)?["newTab"]?.binding?.key, "b")
        XCTAssertNil(restored.shortcutOverrides(for: .linux))
        workspace.setShortcutOverrides(nil, for: .windows)
        XCTAssertEqual(workspace.shortcutOverrides(for: .macOS), restored.shortcutOverrides(for: .macOS))
        XCTAssertEqual(
            ShortcutController(platform: .windows, overrides: workspace.shortcutOverrides(for: .windows))
                .command(matching: .init("t", modifiers: 1 << 18)), .newTab)
    }

    func testLegacyOverridesStayWithTheUpgradingPlatform() throws {
        var workspace = Workspace()
        workspace.shortcutOverrides = ["newTab": .init(binding: .init("j", modifiers: 1 << 19))]
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        XCTAssertEqual(restored.shortcutOverrides(for: .current), workspace.shortcutOverrides)
        for platform in ShortcutPlatform.allCases where platform != .current {
            XCTAssertNil(restored.shortcutOverrides(for: platform))
        }
        workspace.setShortcutOverrides(nil, for: .current)
        XCTAssertNil(workspace.shortcutOverrides)
        XCTAssertTrue(workspace.shortcutOverrides(for: .current)?.isEmpty == true)
    }

    func testConflictScopeAndUnavailableActions() throws {
        let conflict = ["newTab": ShortcutOverride(binding: .init("l", modifiers: 1 << 18))]
        XCTAssertThrowsError(try ShortcutController.validate(conflict, platform: .windows, changing: .newTab)) {
            XCTAssertEqual($0 as? ShortcutError, .conflict(.openLocation))
        }
        let disabled = ShortcutController(platform: .windows, available: { $0 != .newTab })
        XCTAssertNil(disabled.command(matching: .init("t", modifiers: 1 << 18)))
        XCTAssertEqual(
            ShortcutController(platform: .windows, scope: .recentTabs)
                .command(matching: .init("w", modifiers: 1 << 18)), .closeRecentTab)
        XCTAssertEqual(
            ShortcutController(platform: .windows).command(matching: .init("w", modifiers: 1 << 18)), .closeTab)
        XCTAssertNil(
            ShortcutController(platform: .windows, scope: .privateWindow)
                .command(matching: .init("1", modifiers: 1 << 19)))
        try ShortcutController.validate(["newTab": .init(binding: nil)], platform: .windows, changing: .newTab)
    }
}
