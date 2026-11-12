import AppKit

public struct ShortcutBinding: Codable, Hashable, Sendable {
    public let key: String
    public let modifiers: UInt
    public static let modifierMask: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    public static let escape = Self("\u{1B}", [])

    public init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        var key = key.precomposedStringWithCanonicalMapping
        var flags = modifiers.intersection(Self.modifierMask)
        let shifted = ["!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`", "\u{19}": "\t"]
        if let base = shifted[key] { key = base; flags.insert(.shift) }
        if key != key.lowercased() { flags.insert(.shift) }
        self.key = key.lowercased()
        self.modifiers = flags.rawValue
    }

    public var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
    public var isValid: Bool {
        key.utf16.count == 1 && key == key.lowercased()
            && modifiers == flags.intersection(Self.modifierMask).rawValue
            && (self == Self.escape || !flags.intersection([.command, .control, .option]).isEmpty
                || key.unicodeScalars.first!.value >= 0xF700)
    }
    public var display: String {
        let names = [
            "\t": "⇥", "\u{19}": "⇤", "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→",
            "\u{F70F}": "F12", " ": "Space", "\u{1B}": "Esc",
        ]
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + (names[key] ?? key.uppercased())
    }
}

// A missing override inherits defaults; a present nil binding disables the command.
public struct ShortcutOverride: Codable, Equatable, Sendable {
    public let binding: ShortcutBinding?
    public init(binding: ShortcutBinding?) { self.binding = binding }
}

public enum BrowserCommand: String, CaseIterable, Codable, Sendable {
    case newTab, newWindow, openLocation, closeTab, reopenTab, closeWindow, settings, glance, newDocument, privateWindow
    case openFile, sharePage, newProfile, spaceTheme, spaceIcon, resetSpacePins, clearArchive
    case editSpace = "renameSpace"  // Preserve the stored shortcut key.
    case space1, space2, space3, space4, space5, space6, space7, space8, space9
    case newFolder, newSpace, pinTab, duplicateTab, muteTab, resetPin, replacePin, clearTabs
    case nextTab, previousTab, recentTab, previousRecentTab, nextSpace, previousSpace
    case tab1, tab2, tab3, tab4, tab5, tab6, tab7, tab8, lastTab
    case addSplit, moveSplitLeft, moveSplitRight, moveSplitUp, moveSplitDown, rotateSplits, closeSplit
    case copyURL, copyMarkdown, copyQuote, pasteAsTab
    case sidebar, library, downloads, media, spaces, archive, history, viewSource, reader
    case back, forward, reload, forceReload, stop, find, findNext, findPrevious
    case zoomIn, zoomOut, resetZoom, printPage, savePage, developerMode, developerTools, console, inspectElements
    case undo, redo, cut, copy, paste, pasteMatchingStyle, selectAll
    case hideApp, hideOthers, quit, minimize, fullscreen
    case dismissFeature, closeRecentTab

    public var isContextualShortcut: Bool { self == .dismissFeature || self == .closeRecentTab }

    public var requiresRegularWorkspace: Bool {
        switch self {
        case .newSpace, .spaces, .nextSpace, .previousSpace, .editSpace, .spaceTheme, .spaceIcon,
            .newProfile, .newFolder, .pinTab, .resetPin, .replacePin, .resetSpacePins:
            return true
        default:
            return Self.numberedSpaces.contains(self)
        }
    }

    public static let numberedSpaces: [Self] = [.space1, .space2, .space3, .space4, .space5, .space6, .space7, .space8, .space9]
    public static let numberedTabs: [Self] = [.tab1, .tab2, .tab3, .tab4, .tab5, .tab6, .tab7, .tab8]
    public static let splitPaneCommands: [Self] = [
        .moveSplitLeft, .moveSplitRight, .moveSplitUp, .moveSplitDown, .rotateSplits, .closeSplit,
    ]
    public static let legacySpaceEditorCommands: [Self] = [.spaceTheme, .spaceIcon]

    public var title: String {
        if let index = Self.numberedSpaces.firstIndex(of: self) { return "Go to Space \(index + 1)" }
        if let index = Self.numberedTabs.firstIndex(of: self) { return "Go to Sidebar Tab \(index + 1)" }
        switch self {
        case .openFile: return "Open File…"
        case .sharePage: return "Share Page…"
        case .newProfile: return "New Profile…"
        case .editSpace: return "Edit Space…"
        case .spaceTheme: return "Edit Space (Theme Shortcut)"
        case .spaceIcon: return "Edit Space (Icon Shortcut)"
        case .resetSpacePins: return "Reset Pinned Tabs in This Space"
        case .clearArchive: return "Clear Archived Tabs…"
        case .glance: return "New Glance…"
        case .privateWindow: return "New Private Window"
        case .newDocument: return "New Document"
        case .newTab: return "New Tab…"
        case .newWindow: return "New Window"
        case .openLocation: return "Open Location…"
        case .closeTab: return "Close Tab"
        case .reopenTab: return "Reopen Last Closed Tab"
        case .closeWindow: return "Close Window"
        case .settings: return "Browser Settings…"
        case .newFolder: return "New Folder…"
        case .newSpace: return "New Space…"
        case .pinTab: return "Pin/Unpin Tab"
        case .duplicateTab: return "Duplicate Tab"
        case .muteTab: return "Mute/Unmute Tab"
        case .resetPin: return "Reset Pinned Tab"
        case .replacePin: return "Replace Pinned URL with Current"
        case .clearTabs: return "Clear Unpinned Tabs"
        case .nextTab: return "Next Tab"
        case .previousTab: return "Previous Tab"
        case .recentTab: return "Recent Tab Switcher"
        case .previousRecentTab: return "Recent Tab Switcher Backward"
        case .nextSpace: return "Next Space"
        case .previousSpace: return "Previous Space"
        case .lastTab: return "Go to Last Sidebar Tab"
        case .addSplit: return "Add Split View"
        case .moveSplitLeft: return "Move Split Left"
        case .moveSplitRight: return "Move Split Right"
        case .moveSplitUp: return "Move Split Up"
        case .moveSplitDown: return "Move Split Down"
        case .rotateSplits: return "Rotate Splits Clockwise"
        case .closeSplit: return "Unsplit Pane"
        case .copyURL: return "Copy Current URL"
        case .copyMarkdown: return "Copy URL as Markdown"
        case .copyQuote: return "Copy URL as Quote"
        case .pasteAsTab: return "Paste as New Tab"
        case .sidebar: return "Show/Hide Sidebar"
        case .library: return "View Library"
        case .downloads: return "View Downloads"
        case .media: return "View Media"
        case .spaces: return "Manage Spaces…"
        case .archive: return "View Archived Tabs"
        case .history: return "View History"
        case .viewSource: return "View Page Source"
        case .reader: return "Toggle Reader Mode"
        case .back: return "Go Back"
        case .forward: return "Go Forward"
        case .reload: return "Reload Page"
        case .forceReload: return "Force Reload Page"
        case .stop: return "Stop Loading"
        case .find: return "Find…"
        case .findNext: return "Find Next"
        case .findPrevious: return "Find Previous"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        case .resetZoom: return "Actual Size"
        case .printPage: return "Print…"
        case .savePage: return "Save Page As…"
        case .developerMode: return "Developer Mode"
        case .developerTools: return "Developer Tools"
        case .console: return "JavaScript Console"
        case .inspectElements: return "Inspect Elements"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .cut: return "Cut"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .pasteMatchingStyle: return "Paste and Match Style"
        case .selectAll: return "Select All"
        case .hideApp: return "Hide Aven"
        case .hideOthers: return "Hide Others"
        case .quit: return "Quit Aven"
        case .minimize: return "Minimize"
        case .fullscreen: return "Enter/Exit Full Screen"
        case .dismissFeature: return "Dismiss Active Feature"
        case .closeRecentTab: return "Close Highlighted Tab in Switcher"
        default: return rawValue
        }
    }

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
        if let custom = overrides?[rawValue] { return custom.binding.map { [$0] } ?? [] }
        return defaults
    }
}

public enum ShortcutError: Error, Equatable { case invalidBinding, conflict(BrowserCommand) }

public enum ShortcutCatalog {
    public static func validate(_ overrides: [String: ShortcutOverride]?, changing editedCommand: BrowserCommand? = nil)
        throws
    {
        guard (overrides ?? [:]).values.allSatisfy({ $0.binding?.isValid ?? true }) else { throw ShortcutError.invalidBinding }
        var owners = [ShortcutBinding: BrowserCommand]()
        for command in BrowserCommand.allCases {
            for binding in command.bindings(overrides: overrides) {
                guard command == .dismissFeature || binding != .escape else { throw ShortcutError.invalidBinding }
                if let owner = owners[binding], owner != command,
                    editedCommand == nil || editedCommand == owner || editedCommand == command
                {
                    throw ShortcutError.conflict(editedCommand == owner ? command : owner)
                }
                owners[binding] = command
            }
        }
    }

    public static func resolve(_ overrides: [String: ShortcutOverride]?) -> [BrowserCommand: [ShortcutBinding]] {
        // User bindings win over new defaults after an upgrade; malformed settings cannot break tab restoration.
        let custom = BrowserCommand.allCases.filter { overrides?[$0.rawValue] != nil }
        let inherited = BrowserCommand.allCases.filter { overrides?[$0.rawValue] == nil }
        var claimed = Set<ShortcutBinding>()
        var result = [BrowserCommand: [ShortcutBinding]]()
        for command in custom + inherited {
            result[command] = command.bindings(overrides: overrides).filter {
                $0.isValid && (command == .dismissFeature || $0 != .escape) && claimed.insert($0).inserted
            }
        }
        return result
    }
}
