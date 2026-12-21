import AvenKit
import Foundation

struct CommandAction: Equatable {
    enum Target: Hashable {
        case command(BrowserCommand)
        case menu(String)
        case settings(SettingsSection)
        case chromium(String)
        case siteSettings, keepPin
        case folder(UUID?)
        case move(UUID)
        case focusSpace(UUID)
        case profile(UUID)
        case moveNew, changeIcon, editPin, toggleEssential, originalURL, newWindowForTab
    }

    let target: Target
    let title: String
    let category: String
    let symbol: String
    let shortcut: String?
    let unavailable: String?
    private let name: String
    private let search: String

    init(
        _ target: Target, _ title: String, category: String = "Command", symbol: String = "keyboard",
        keywords: String = "", shortcut: String? = nil, unavailable: String? = nil
    ) {
        self.target = target
        self.title = title
        self.category = category
        self.symbol = symbol
        self.shortcut = shortcut
        self.unavailable = unavailable
        name = Self.normalize(title)
        search = Self.normalize([title, keywords, category, shortcut ?? ""].joined(separator: " "))
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "/", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matches(_ actions: [Self], query: String) -> [Self] {
        let text = normalize(query)
        guard !text.isEmpty else { return actions }
        let tokens = text.split(whereSeparator: \.isWhitespace)
        return actions.compactMap { item -> (Int, Self)? in
            guard tokens.allSatisfy({ item.search.contains($0) }) else { return nil }
            let rank =
                item.name == text || (item.target == .command(.settings) && text == "settings")
                ? 0 : item.name.hasPrefix(text) ? 1 : item.name.contains(text) ? 2 : 3
            return (rank, item)
        }.sorted { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1.unavailable == nil && rhs.1.unavailable != nil
        }.map(\.1)
    }

    static func browser(
        _ command: BrowserCommand, state: BrowserMenuState, bindings: [ShortcutBinding],
        title: String? = nil, restriction: String? = nil
    ) -> Self? {
        guard command.isAvailableOnMac, !BrowserCommand.legacySpaceEditorCommands.contains(command) else { return nil }
        let status = state.status(for: command)
        let reason: String?
        if let restriction {
            reason = restriction
        } else if command == .closeRecentTab {
            reason = "Only in the tab switcher"
        } else if state.isPrivate && (command.requiresRegularWorkspace || [.glance, .history].contains(command)) {
            reason = "Regular windows only"
        } else if status.enabled {
            reason = nil
        } else if command == .addSplit && state.selectedTab != nil {
            reason = "Split View is full (4 pages)"
        } else if BrowserCommand.splitPaneCommands.contains(command) {
            reason = "Open a split first"
        } else if [.clearArchive, .reopenTab].contains(command) {
            reason = "No archived tabs"
        } else if [.replacePin, .resetPin].contains(command) {
            reason = "Select a pinned tab"
        } else {
            reason = state.selectedTab == nil ? "Open a tab first" : "Unavailable here"
        }
        let section: LibrarySection? =
            switch command {
            case .downloads: .downloads
            case .media: .media
            case .spaces: .spaces
            case .archive: .archived
            default: nil
            }
        let aliases: String =
            switch command {
            case .media: "clipboard"
            case .archive: "closed tabs"
            case .settings: "aven settings preferences"
            case .copyURL: "copy link address"
            case .openLocation: "edit url address bar"
            case .addSplit: "split pane tile side by side"
            case .closeSplit: "close split"
            case .glance: "quick browser"
            case .editSpace: "rename space theme icon"
            case .privateWindow: "incognito"
            case .developerTools: "devtools inspector"
            case .resetZoom: "reset zoom"
            case .reload, .forceReload: "refresh"
            default: ""
            }
        let keywords = [command.title, aliases, section == nil ? "" : "open drawer"] + bindings.map(\.display)
        return Self(
            .command(command), title ?? section?.rawValue ?? status.title ?? command.title,
            category: section == nil ? "Command" : "Library", symbol: section?.librarySymbol ?? "keyboard",
            keywords: keywords.joined(separator: " "), shortcut: bindings.first?.display, unavailable: reason)
    }

    static let settings: [Self] = SettingsSection.allCases.map { section in
        let aliases: String =
            switch section {
            case .general: "default browser sidebar language appearance tab switcher ctrl tab gallery recent tabs"
            case .privacy: "ad blocker tracking cookies transparency"
            case .profiles: "search engines"
            case .autofill: "save passwords addresses payments"
            case .links: "traffic control website profiles quick view glance routing"
            case .advanced: "remote debugging developer import export backup restore"
            case .icon: "app icon"
            case .shortcuts: "hotkeys keybindings keyboard"
            default: ""
            }
        return Self(
            .settings(section), section.rawValue, category: "Aven Settings", symbol: "gearshape",
            keywords: "\(aliases) \(section.summary ?? "")")
    }

    // These routes are available in the pinned macOS engine. Free text only becomes a search parameter.
    static let chromium: [Self] = {
        let pages = [
            ("Chromium Settings", "", "more settings"),
            ("Privacy and Security", "privacy", "permissions"),
            ("Site Settings", "content", "permissions"),
            ("All Sites", "content/all", "data storage permissions"),
            ("Security", "security", "safe browsing secure DNS HTTPS"),
            ("Third-Party Cookies", "cookies", "tracking"),
            ("Clear Browsing Data", "clearBrowserData", "clear cache cookies history"),
            ("Search Engine", "search", "default"),
            ("Manage Search Engines", "searchEngines", "site search"),
            ("Passwords and Autofill", "autofill", "passwords"),
            ("Addresses", "contactInfo", "autofill"),
            ("Payment Methods", "payments", "cards"),
            ("Passkeys", "passkeys", "authentication"),
            ("Appearance", "appearance", "theme zoom"),
            ("Fonts", "fonts", "size"),
            ("Performance", "performance", "memory saver energy"),
            ("On Startup", "onStartup", "start pages"),
            ("Languages", "languages", "translate spelling"),
            ("Accessibility", "accessibility", ""),
            ("System", "system", "hardware graphics acceleration proxy"),
            ("Reset Settings", "reset", "restore defaults"),
            ("Camera", "content/camera", "video"),
            ("Microphone", "content/microphone", "mic audio"),
            ("Location", "content/location", "geolocation"),
            ("Notifications", "content/notifications", "push"),
            ("Clipboard", "content/clipboard", "paste"),
            ("Sound", "content/sound", "audio"),
            ("Pop-ups and Redirects", "content/popups", "popups"),
            ("JavaScript", "content/javascript", "scripts"),
            ("Images", "content/images", ""),
            ("PDF Documents", "content/pdfDocuments", ""),
            ("Automatic Downloads", "content/automaticDownloads", ""),
            ("Zoom Levels", "content/zoomLevels", ""),
            ("Background Sync", "content/backgroundSync", ""),
            ("Insecure Content", "content/insecureContent", ""),
            ("Site Data", "content/siteData", "storage"),
            ("Window Management", "content/windowManagement", "screens"),
            ("File System Access", "content/filesystem", "files"),
            ("Protocol Handlers", "handlers", "links"),
            ("USB Devices", "content/usbDevices", ""),
            ("Serial Ports", "content/serialPorts", ""),
            ("HID Devices", "content/hidDevices", ""),
        ]
        return pages.map { title, path, keywords in
            Self(
                .chromium("chrome://settings/" + path), title, category: "Chromium Settings", symbol: "gearshape",
                keywords: "chrome settings \(keywords)" + (path.hasPrefix("content/") ? " site permissions" : ""))
        }
    }()

    static func settingsSearch(_ query: String) -> Self? {
        let lower = query.lowercased()
        guard let prefix = ["chrome settings ", "chromium settings ", "settings "].first(where: lower.hasPrefix)
        else { return nil }
        let text = query.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var components = URLComponents(string: "chrome://settings/") else { return nil }
        components.queryItems = [URLQueryItem(name: "search", value: text)]
        guard let url = components.string else { return nil }
        return Self(
            .chromium(url), "Search Chromium settings for “\(text)”", category: "Chromium Settings", symbol: "gearshape"
        )
    }
}

enum CommandRow: Equatable {
    case destination(CommandBarResult)
    case action(CommandAction)
    case browse(String)

    static func providerForTab(_ selected: Self?, rows: [Self], searching: Bool) -> SearchProvider? {
        if case .destination(.provider(let provider)) = selected { return provider }
        guard selected == .destination(.navigation), searching else { return nil }
        for row in rows {
            if case .destination(.provider(let provider)) = row { return provider }
        }
        return nil
    }

    static func commandQuery(_ query: String, enabled: Bool) -> String? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, text.first == ">" else { return nil }
        return text.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func rows(
        query: String, enabled: Bool, actions: [CommandAction], destinations: @autoclosure () -> [CommandBarResult]
    ) -> [Self] {
        let command = commandQuery(query, enabled: enabled)
        let text = command ?? query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows = command == nil ? destinations().map(Self.destination) : []
        guard enabled else { return rows }
        if command == nil {
            if text.isEmpty { rows.append(.browse("")) }
            guard text.count >= 2 else { return rows }
        }
        var matches = CommandAction.matches(actions, query: text)
        if let search = CommandAction.settingsSearch(text),
            actions.contains(where: { $0.target == .chromium("chrome://settings/") })
        {
            matches.append(search)
        }
        if command != nil { return matches.map(Self.action) }
        guard !matches.isEmpty else { return rows }
        // Actions follow the input, open tabs and providers in either ordering.
        guard rows.contains(.destination(.navigation)) else { return rows }
        let index =
            rows.firstIndex { row in
                switch row {
                case .destination(.tab), .destination(.provider), .destination(.navigation): false
                default: true
                }
            } ?? rows.endIndex
        var insertions = matches.prefix(4).map(Self.action)
        if matches.count > 4 { insertions.append(.browse(text)) }
        rows.insert(contentsOf: insertions, at: index)
        return rows
    }
}

/// A completed list may stay on screen during a local lookup. It never supplies a submission.
struct CommandDisplay {
    let lookup: CommandBarSession.Lookup
    let rows: [CommandRow]
    let unavailable: Bool

    func canRetain(for next: CommandBarSession.Lookup) -> Bool {
        lookup.sharesResultsContext(with: next) && !rows.isEmpty
    }
}
