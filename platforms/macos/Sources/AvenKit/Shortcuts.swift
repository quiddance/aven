import AppKit
import AvenCore

public typealias ShortcutBinding = AvenCore.ShortcutBinding
public typealias ShortcutOverride = AvenCore.ShortcutOverride
public typealias BrowserCommand = AvenCore.BrowserCommand
public typealias ShortcutError = AvenCore.ShortcutError
public typealias ShortcutCatalog = AvenCore.ShortcutCatalog
public typealias ShortcutController = AvenCore.ShortcutController
public typealias ShortcutScope = AvenCore.ShortcutScope

extension ShortcutBinding {
    public static var modifierMask: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: supportedModifiers) }

    public init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        self.init(key, modifiers: modifiers.rawValue)
    }

    public var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    public var display: String {
        let names = [
            "\t": "⇥", "\u{19}": "⇤", "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→",
            "\u{F70F}": "F12", " ": "Space", "\u{1B}": "Esc",
        ]
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + (names[key] ?? key.uppercased())
    }
}

extension BrowserCommand {
    public var isAvailableOnMac: Bool { self != .newDocument && !isMobileOnly && isCatalogShortcut }

    public var defaults: [ShortcutBinding] { defaultBindings(on: .macOS) }
}
