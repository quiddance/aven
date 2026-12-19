import AppKit
import Carbon
import XCTest
@testable import AvenKit
@testable import AvenUI

final class ShortcutLayoutTests: XCTestCase {
    @MainActor
    private func event(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: UInt16(code)))
    }

    @MainActor
    private func table(_ id: String) throws -> [UInt16: String] {
        let sources = try XCTUnwrap(TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource])
        let source = try XCTUnwrap(
            sources.first { source in
                guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
                return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String == id
            })
        return ShortcutLayout.characters(in: source)
    }

    @MainActor
    func testAllDefaultChordsRoundTripAcrossInputSources() throws {
        let russian = try table("com.apple.keylayout.RussianWin")
        for name in ["US", "German", "French", "Dvorak"] {
            let latin = try table("com.apple.keylayout." + name)
            let layout = ShortcutLayout(ascii: latin, enabled: [latin, russian])
            for command in BrowserCommand.allCases where command.isAvailableOnMac {
                for binding in command.defaults where binding != .escape {
                    let code = try XCTUnwrap(layout.keyCode(for: binding.key), "\(name) \(command)")
                    for source in [latin, russian] {
                        let raw = source[UInt16(code)] ?? binding.key
                        let press = try event(Int(code), raw, binding.flags)
                        XCTAssertEqual(layout.binding(for: press), binding, "\(name) \(command) \(raw)")
                    }
                }
            }
        }
    }

    @MainActor
    func testUSAndRussianLayoutDataResolveTheSameGlanceKey() throws {
        let us = try table("com.apple.keylayout.US")
        let russian = try table("com.apple.keylayout.RussianWin")
        let code = UInt16(kVK_ANSI_N)
        XCTAssertEqual(us[code], "n")
        XCTAssertEqual(russian[code], "т")
        let layout = ShortcutLayout(ascii: us, enabled: [us, russian])
        let binding = try XCTUnwrap(BrowserCommand.glance.defaults.first)
        for key in ["n", "т"] {
            let press = try event(kVK_ANSI_N, key, [.command, .option])
            XCTAssertEqual(layout.binding(for: press), binding)
        }
        XCTAssertEqual(GlanceCoordinator.HotKeyState.resolve(binding, layout: layout), .ready(binding, UInt32(code)))
        XCTAssertEqual(
            GlanceCoordinator.HotKeyState.resolve(binding, layout: ShortcutLayout(ascii: [:])),
            .ready(binding, UInt32(code)))
        XCTAssertEqual(GlanceCoordinator.HotKeyState.resolve(nil, layout: layout), .unavailable)
        XCTAssertEqual(GlanceCoordinator.HotKeyState.resolve(ShortcutBinding("☃"), layout: layout), .unavailable)
    }

    @MainActor
    func testLocalizedEventsResolveBrowserMenuGlanceRecentTabsAndNumberedTiles() throws {
        let layout = ShortcutLayout(ascii: [:])
        let cases: [(Int, String, NSEvent.ModifierFlags, BrowserCommand)] = [
            (kVK_ANSI_T, "е", .command, .newTab), (kVK_ANSI_L, "д", .command, .openLocation),
            (kVK_ANSI_F, "а", .command, .find), (kVK_ANSI_W, "ц", .command, .closeTab),
            (kVK_ANSI_C, "С", [.command, .shift], .copyURL), (kVK_ANSI_V, "м", .command, .paste),
            (kVK_ANSI_LeftBracket, "х", .command, .back), (kVK_ANSI_RightBracket, "ъ", .command, .forward),
            (kVK_ANSI_I, "ш", [.command, .option], .developerTools),
            (kVK_ANSI_N, "Т", [.command, .shift], .privateWindow),
            (kVK_ANSI_Equal, "+", [.control, .shift], .addSplit),
            (kVK_Tab, "\t", .control, .recentTab), (kVK_ANSI_W, "ц", .control, .closeRecentTab),
        ]
        for (code, text, flags, command) in cases {
            let binding = layout.binding(for: try event(code, text, flags))
            let scope: ShortcutScope = command == .closeRecentTab ? .recentTabs : .regular
            let controller = ShortcutController(platform: .macOS, scope: scope)
            XCTAssertEqual(controller.command(matching: binding), command)
        }
        let copy = layout.binding(for: try event(kVK_ANSI_C, "С", [.command, .shift]))
        XCTAssertEqual(ShortcutController(platform: .macOS, scope: .glance).command(matching: copy), .copyURL)
        let tile = layout.binding(for: try event(kVK_ANSI_3, "٣", .command))
        XCTAssertEqual(CommandBar.historyIndex(tile), 2)
    }

    @MainActor
    func testOverridesAndRecorderShareOneKeyWithoutRewritingSavedSettings() throws {
        let code = UInt16(kVK_ANSI_N)
        let layout = ShortcutLayout(ascii: [:], enabled: [[code: "т"]])
        let saved = ["glance": ShortcutOverride(binding: ShortcutBinding("т", [.command, .control]))]
        let overrides = layout.overrides(saved)
        let resolver = ShortcutController(platform: .macOS, overrides: overrides)
        let original = try event(kVK_ANSI_N, "т", [.command, .control])
        let switched = try event(kVK_ANSI_N, "n", [.command, .control])
        XCTAssertEqual(layout.binding(for: original), layout.binding(for: switched))
        XCTAssertEqual(resolver.command(matching: layout.binding(for: switched)), .glance)
        XCTAssertNil(resolver.command(matching: ShortcutBinding("n", [.command, .option])))
        XCTAssertEqual(saved["glance"]?.binding?.key, "т")
        let disabled = layout.overrides(["glance": ShortcutOverride(binding: nil)])
        XCTAssertEqual(ShortcutController(platform: .macOS, overrides: disabled).bindings[.glance], [])
    }

    @MainActor
    func testTextCompositionSpecialKeysAndLatinLayoutsKeepTheirMeanings() throws {
        let layout = ShortcutLayout(ascii: [UInt16(kVK_ANSI_Y): "z", UInt16(kVK_ANSI_Z): "y"])
        XCTAssertEqual(layout.keyCode(for: "z"), UInt32(kVK_ANSI_Y))
        XCTAssertEqual(layout.binding(for: try event(kVK_ANSI_Y, "н", .command)), ShortcutBinding("z"))
        XCTAssertEqual(layout.binding(for: try event(kVK_ANSI_N, "т", [])).key, "т")
        XCTAssertEqual(layout.binding(for: try event(kVK_Escape, "\u{1B}", [])), .escape)
        XCTAssertEqual(layout.keyCode(for: "\u{F70F}"), UInt32(kVK_F12))
        XCTAssertEqual(layout.keyCode(for: "\u{F702}"), UInt32(kVK_LeftArrow))
        XCTAssertEqual(
            layout.binding(for: try event(kVK_Tab, "\u{19}", [.control, .shift])),
            ShortcutBinding("\t", [.control, .shift]))
    }
}
