import AppKit
import AvenCore

public typealias ShortcutBinding = AvenCore.ShortcutBinding
public typealias ShortcutOverride = AvenCore.ShortcutOverride
public typealias BrowserCommand = AvenCore.BrowserCommand
public typealias ShortcutError = AvenCore.ShortcutError
public typealias ShortcutCatalog = AvenCore.ShortcutCatalog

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
    public var defaults: [ShortcutBinding] {
        if let index = Self.numberedSpaces.firstIndex(of: self) { return [.init(String(index + 1), .option)] }
        if let index = Self.numberedTabs.firstIndex(of: self) { return [.init(String(index + 1))] }
        switch self {
        case .glance: return [.init("n", [.command, .option])]
        case .newTab: return [.init("t")]
        case .newWindow: return [.init("n")]
        case .openLocation: return [.init("l")]
        case .closeTab: return [.init("w")]
        case .reopenTab: return [.init("T")]
        case .closeWindow: return [.init("W")]
        case .settings: return [.init(",")]
        case .privateWindow: return [.init("N")]
        case .pinTab: return [.init("d")]
        case .clearTabs: return [.init("K")]
        case .nextTab: return [.init("\u{F701}", [.command, .option]), .init("\u{F703}", [.command, .control])]
        case .previousTab: return [.init("\u{F700}", [.command, .option]), .init("\u{F702}", [.command, .control])]
        case .recentTab: return [.init("\t", .control)]
        case .previousRecentTab: return [.init("\u{19}", [.control, .shift]), .init("`", .control)]
        case .nextSpace: return [.init("\u{F703}", [.command, .option])]
        case .previousSpace: return [.init("\u{F702}", [.command, .option])]
        case .lastTab: return [.init("9")]
        case .addSplit: return [.init("=", [.control, .shift])]
        case .closeSplit: return [.init("-", [.control, .shift])]
        case .copyURL: return [.init("C")]
        case .copyMarkdown: return [.init("C", [.command, .option])]
        case .copyQuote: return [.init("C", [.command, .control])]
        case .pasteAsTab: return [.init("v", [.command, .option])]
        case .sidebar: return [.init("s")]
        case .developerMode: return [.init("d", .control)]
        case .library: return [.init("L")]
        case .downloads: return [.init("J")]
        case .history: return [.init("y")]
        case .viewSource: return [.init("u", [.command, .option])]
        case .back: return [.init("["), .init("\u{F702}")]
        case .forward: return [.init("]"), .init("\u{F703}")]
        case .reload: return [.init("r")]
        case .forceReload: return [.init("R")]
        case .stop: return [.init(".")]
        case .find: return [.init("f")]
        case .findNext: return [.init("g")]
        case .findPrevious: return [.init("G")]
        case .zoomIn: return [.init("+"), .init("=")]
        case .zoomOut: return [.init("-")]
        case .resetZoom: return [.init("0")]
        case .printPage: return [.init("p")]
        case .savePage: return [.init("S")]
        case .developerTools: return [.init("i", [.command, .option]), .init("\u{F70F}")]
        case .console: return [.init("j", [.command, .option])]
        case .inspectElements: return [.init("c", [.command, .option])]
        case .undo: return [.init("z")]
        case .redo: return [.init("Z")]
        case .cut: return [.init("x")]
        case .copy: return [.init("c")]
        case .paste: return [.init("v")]
        case .pasteMatchingStyle: return [.init("V")]
        case .selectAll: return [.init("a")]
        case .hideApp: return [.init("h")]
        case .hideOthers: return [.init("h", [.command, .option])]
        case .quit: return [.init("q")]
        case .minimize: return [.init("m")]
        case .fullscreen: return [.init("f", [.command, .control])]
        case .dismissFeature: return [.escape]
        case .closeRecentTab: return [.init("w", .control)]
        default: return []
        }
    }

    public func bindings(overrides: [String: ShortcutOverride]?) -> [ShortcutBinding] {
        guard !isMobileOnly else { return [] }
        return bindings(overrides: overrides, defaults: \.defaults)
    }
}

extension ShortcutCatalog {
    public static func validate(_ overrides: [String: ShortcutOverride]?, changing editedCommand: BrowserCommand? = nil)
        throws
    {
        guard editedCommand?.isMobileOnly != true else { throw ShortcutError.invalidBinding }
        try validate(macOverrides(overrides), changing: editedCommand, defaults: \.defaults)
    }

    public static func resolve(_ overrides: [String: ShortcutOverride]?) -> [BrowserCommand: [ShortcutBinding]] {
        resolve(macOverrides(overrides), defaults: \.defaults)
    }

    private static func macOverrides(_ overrides: [String: ShortcutOverride]?) -> [String: ShortcutOverride]? {
        overrides?.filter { BrowserCommand(rawValue: $0.key)?.isMobileOnly != true }
    }
}
