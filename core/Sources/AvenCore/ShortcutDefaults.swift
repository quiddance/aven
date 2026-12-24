import Foundation

public enum ShortcutPlatform: String, Codable, CaseIterable, Sendable {
    case macOS, windows, linux

    public static var current: Self {
        #if os(Windows)
            .windows
        #elseif os(Linux)
            .linux
        #else
            .macOS
        #endif
    }
}

extension BrowserCommand {
    public func defaultBindings(on platform: ShortcutPlatform) -> [ShortcutBinding] {
        if platform == .windows && self == .viewSource {
            // Match Chromium's Windows page menu and retain Aven's original chord.
            let control: UInt = 1 << 18
            return [.init("u", modifiers: control), .init("u", modifiers: control | (1 << 19))]
        }
        return platform == .macOS ? macOSShortcutDefaults(self) : desktopShortcutDefaults(self)
    }
}

private func macOSShortcutDefaults(_ command: BrowserCommand) -> [ShortcutBinding] {
    let primary: UInt = 1 << 20
    let control: UInt = 1 << 18
    let shift: UInt = 1 << 17
    let alt: UInt = 1 << 19
    func chord(_ key: String, _ flags: UInt = 1 << 20) -> ShortcutBinding { .init(key, modifiers: flags) }
    if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) { return [chord(String(index + 1), alt)] }
    if let index = BrowserCommand.numberedTabs.firstIndex(of: command) { return [chord(String(index + 1))] }
    switch command {
    case .glance: return [chord("n", primary | alt)]
    case .newTab: return [chord("t")]
    case .newWindow: return [chord("n")]
    case .openLocation: return [chord("l")]
    case .closeTab: return [chord("w")]
    case .reopenTab: return [chord("T")]
    case .closeWindow: return [chord("W")]
    case .settings: return [chord(",")]
    case .privateWindow: return [chord("N")]
    case .pinTab: return [chord("d")]
    case .clearTabs: return [chord("K")]
    case .nextTab: return [chord("\u{F701}", primary | alt), chord("\u{F703}", primary | control)]
    case .previousTab: return [chord("\u{F700}", primary | alt), chord("\u{F702}", primary | control)]
    case .recentTab: return [chord("\t", control)]
    case .previousRecentTab: return [chord("\u{19}", control | shift), chord("`", control)]
    case .nextSpace: return [chord("\u{F703}", primary | alt)]
    case .previousSpace: return [chord("\u{F702}", primary | alt)]
    case .lastTab: return [chord("9")]
    case .addSplit: return [chord("=", control | shift)]
    case .closeSplit: return [chord("-", control | shift)]
    case .copyURL: return [chord("C")]
    case .copyMarkdown: return [chord("C", primary | alt)]
    case .copyQuote: return [chord("C", primary | control)]
    case .pasteAsTab: return [chord("v", primary | alt)]
    case .sidebar: return [chord("s")]
    case .developerMode: return [chord("d", control)]
    case .library: return [chord("L")]
    case .downloads: return [chord("J")]
    case .media: return [chord("M")]
    case .spaces: return [chord("s", primary | alt)]
    case .archive: return [chord("A")]
    case .history: return [chord("y")]
    case .viewSource: return [chord("u", primary | alt)]
    case .back: return [chord("["), chord("\u{F702}")]
    case .forward: return [chord("]"), chord("\u{F703}")]
    case .reload: return [chord("r")]
    case .forceReload: return [chord("R")]
    case .stop: return [chord(".")]
    case .find: return [chord("f")]
    case .findNext: return [chord("g")]
    case .findPrevious: return [chord("G")]
    case .zoomIn: return [chord("+"), chord("=")]
    case .zoomOut: return [chord("-")]
    case .resetZoom: return [chord("0")]
    case .printPage: return [chord("p")]
    case .savePage: return [chord("S")]
    case .developerTools: return [chord("i", primary | alt), chord("\u{F70F}")]
    case .console: return [chord("j", primary | alt)]
    case .inspectElements: return [chord("c", primary | alt)]
    case .undo: return [chord("z")]
    case .redo: return [chord("Z")]
    case .cut: return [chord("x")]
    case .copy: return [chord("c")]
    case .paste: return [chord("v")]
    case .pasteMatchingStyle: return [chord("V")]
    case .selectAll: return [chord("a")]
    case .hideApp: return [chord("h")]
    case .hideOthers: return [chord("h", primary | alt)]
    case .quit: return [chord("q")]
    case .minimize: return [chord("m")]
    case .fullscreen: return [chord("f", primary | control)]
    case .dismissFeature: return [.escape]
    case .closeRecentTab: return [chord("w", control)]
    default: return []
    }
}

private func desktopShortcutDefaults(_ command: BrowserCommand) -> [ShortcutBinding] {
    let control: UInt = 1 << 18
    let shift: UInt = 1 << 17
    let alt: UInt = 1 << 19
    func chord(_ key: String, _ flags: UInt = 1 << 18) -> ShortcutBinding { .init(key, modifiers: flags) }
    if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) { return [chord(String(index + 1), alt)] }
    if let index = BrowserCommand.numberedTabs.firstIndex(of: command) { return [chord(String(index + 1))] }
    switch command {
    case .newTab: return [chord("t")]
    case .newWindow: return [chord("n")]
    case .openLocation: return [chord("l")]
    case .closeTab, .closeRecentTab: return [chord("w")]
    case .reopenTab: return [chord("t", control | shift)]
    case .closeWindow: return [chord("w", control | shift)]
    case .settings: return [chord(",")]
    case .glance: return [chord("n", control | alt)]
    case .privateWindow: return [chord("n", control | shift)]
    case .openFile: return [chord("o")]
    case .pinTab: return [chord("d")]
    case .clearTabs: return [chord("k", control | shift)]
    case .nextTab: return [chord("\u{F701}", control | alt)]
    case .previousTab: return [chord("\u{F700}", control | alt)]
    case .recentTab: return [chord("\t")]
    case .previousRecentTab: return [chord("\t", control | shift), chord("`")]
    case .nextSpace: return [chord("\u{F703}", control | alt)]
    case .previousSpace: return [chord("\u{F702}", control | alt)]
    case .lastTab: return [chord("9")]
    case .addSplit: return [chord("=", control | shift)]
    case .closeSplit: return [chord("-", control | shift)]
    case .copyURL: return [chord("c", control | shift)]
    case .copyMarkdown: return [chord("c", control | alt | shift)]
    case .pasteAsTab: return [chord("v", control | alt)]
    case .sidebar: return [chord("s")]
    case .developerMode: return [chord("d", control | alt)]
    case .library: return [chord("l", control | shift)]
    case .downloads: return [chord("j", control | shift)]
    case .media: return [chord("m", control | shift)]
    case .history: return [chord("h")]
    case .viewSource: return [chord("u", control | alt)]
    case .back: return [chord("\u{F702}", alt)]
    case .forward: return [chord("\u{F703}", alt)]
    case .reload: return [chord("r")]
    case .forceReload: return [chord("r", control | shift)]
    case .stop: return [chord(".")]
    case .find: return [chord("f")]
    case .findNext: return [chord("g")]
    case .findPrevious: return [chord("g", control | shift)]
    case .zoomIn: return [chord("=")]
    case .zoomOut: return [chord("-")]
    case .resetZoom: return [chord("0")]
    case .printPage: return [chord("p")]
    case .savePage: return [chord("s", control | shift)]
    case .developerTools: return [chord("i", control | alt), chord("\u{F70F}", 0)]
    case .console: return [chord("j", control | alt)]
    case .inspectElements: return [chord("c", control | alt)]
    case .undo: return [chord("z")]
    case .redo: return [chord("y"), chord("z", control | shift)]
    case .cut: return [chord("x")]
    case .copy: return [chord("c")]
    case .paste: return [chord("v")]
    case .pasteMatchingStyle: return [chord("v", control | shift)]
    case .selectAll: return [chord("a")]
    case .quit: return [chord("q")]
    case .minimize: return [chord("m")]
    case .fullscreen: return [chord("\u{F70E}", 0)]
    case .dismissFeature: return [.escape]
    default: return []
    }
}
