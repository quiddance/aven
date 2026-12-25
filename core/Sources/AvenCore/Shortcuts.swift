import Foundation

public struct ShortcutBinding: Codable, Hashable, Sendable {
    public let key: String
    public let modifiers: UInt
    // Persisted modifier bits match the original macOS shortcut encoding.
    package static let shift: UInt = 1 << 17
    package static let control: UInt = 1 << 18
    package static let option: UInt = 1 << 19
    package static let command: UInt = 1 << 20
    package static let supportedModifiers = shift | control | option | command
    public static let escape = Self("\u{1B}", modifiers: 0)

    public init(_ key: String, modifiers: UInt) {
        var key = key.precomposedStringWithCanonicalMapping
        var flags = modifiers & Self.supportedModifiers
        let shifted = [
            "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
            "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
            "~": "`", "\u{19}": "\t",
        ]
        if let base = shifted[key] { key = base; flags |= Self.shift }
        if key != key.lowercased() { flags |= Self.shift }
        self.key = key.lowercased()
        self.modifiers = flags
    }

    public var isValid: Bool {
        key.utf16.count == 1 && key == key.lowercased()
            && modifiers == modifiers & Self.supportedModifiers
            && (self == Self.escape || modifiers & (Self.command | Self.control | Self.option) != 0
                || key.unicodeScalars.first!.value >= 0xF700)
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
    case copyURL, copyExactURL, copyMarkdown, copyQuote, pasteAsTab
    case sidebar, library, downloads, media, spaces, archive, history, viewSource, reader
    case back, forward, reload, forceReload, stop, find, findNext, findPrevious
    case zoomIn, zoomOut, resetZoom, printPage, savePage, developerMode, developerTools, console, inspectElements
    case undo, redo, cut, copy, paste, pasteMatchingStyle, selectAll
    case hideApp, hideOthers, quit, minimize, fullscreen
    case dismissFeature, closeRecentTab, openRecentTab
    case moveTabUp, moveTabDown, focusBrowserToolbar

    package var isCatalogShortcut: Bool { self != .openRecentTab }
    package static let catalogCommands = allCases.filter(\.isCatalogShortcut)
    package var isMobileOnly: Bool { self == .moveTabUp || self == .moveTabDown || self == .focusBrowserToolbar }

    public var isContextualShortcut: Bool {
        self == .dismissFeature || self == .closeRecentTab || self == .openRecentTab
    }

    public var requiresRegularWorkspace: Bool {
        switch self {
        case .newSpace, .spaces, .nextSpace, .previousSpace, .editSpace, .spaceTheme, .spaceIcon,
            .newProfile, .newFolder, .pinTab, .resetPin, .replacePin, .resetSpacePins:
            return true
        default:
            return Self.numberedSpaces.contains(self)
        }
    }

    public static let numberedSpaces: [Self] = [
        .space1, .space2, .space3, .space4, .space5, .space6, .space7, .space8, .space9,
    ]
    public static let numberedTabs: [Self] = [.tab1, .tab2, .tab3, .tab4, .tab5, .tab6, .tab7, .tab8]
    public static let splitPaneCommands: [Self] = [
        .moveSplitLeft, .moveSplitRight, .moveSplitUp, .moveSplitDown, .rotateSplits, .closeSplit,
    ]
    public static let legacySpaceEditorCommands: [Self] = [.spaceTheme, .spaceIcon]

    package func title(on platform: ShortcutPlatform) -> String {
        self == .copyURL && platform == .macOS ? "Copy Clean Link" : title
    }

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
        case .focusBrowserToolbar: return "Focus Browser Toolbar"
        case .moveTabUp: return "Move Tab Up"
        case .moveTabDown: return "Move Tab Down"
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
        case .copyExactURL: return "Copy Exact URL"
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
        case .openRecentTab: return "Open Highlighted Tab in Switcher"
        default: return rawValue
        }
    }

    public func bindings(overrides: [String: ShortcutOverride]?, defaults: (Self) -> [ShortcutBinding])
        -> [ShortcutBinding]
    {
        guard isCatalogShortcut else { return [] }
        if let custom = overrides?[rawValue] { return custom.binding.map { [$0] } ?? [] }
        return defaults(self)
    }
}

public enum ShortcutError: Error, Equatable { case invalidBinding, conflict(BrowserCommand) }

public enum ShortcutCatalog {
    // Validation and dispatch must agree on the owner when a customized key
    // shadows a default introduced by an upgrade or a keyboard layout change.
    private static func bindingOrder(_ overrides: [String: ShortcutOverride]?) -> [BrowserCommand] {
        let custom = BrowserCommand.catalogCommands.filter { overrides?[$0.rawValue] != nil }
        let inherited = BrowserCommand.catalogCommands.filter { overrides?[$0.rawValue] == nil }
        return custom + inherited
    }

    public static func validate(
        _ overrides: [String: ShortcutOverride]?, changing editedCommand: BrowserCommand? = nil,
        defaults: (BrowserCommand) -> [ShortcutBinding]
    )
        throws
    {
        guard editedCommand?.isCatalogShortcut != false,
            (overrides ?? [:]).allSatisfy({ id, override in
                BrowserCommand(rawValue: id)?.isCatalogShortcut == false || (override.binding?.isValid ?? true)
            })
        else {
            throw ShortcutError.invalidBinding
        }
        var owners = [ShortcutBinding: BrowserCommand]()
        for command in bindingOrder(overrides) {
            for binding in command.bindings(overrides: overrides, defaults: defaults) {
                guard command == .dismissFeature || binding != .escape else { throw ShortcutError.invalidBinding }
                if let owner = owners[binding], owner != command,
                    editedCommand == nil || editedCommand == owner || editedCommand == command
                {
                    throw ShortcutError.conflict(editedCommand == owner ? command : owner)
                }
                if owners[binding] == nil { owners[binding] = command }
            }
        }
    }

    public static func resolve(
        _ overrides: [String: ShortcutOverride]?, defaults: (BrowserCommand) -> [ShortcutBinding]
    ) -> [BrowserCommand: [ShortcutBinding]] {
        // User bindings win over new defaults after an upgrade; malformed settings cannot break tab restoration.
        var claimed = Set<ShortcutBinding>()
        var result = [BrowserCommand: [ShortcutBinding]]()
        for command in bindingOrder(overrides) {
            result[command] = command.bindings(overrides: overrides, defaults: defaults).filter {
                $0.isValid && (command == .dismissFeature || $0 != .escape) && claimed.insert($0).inserted
            }
        }
        return result
    }
}
