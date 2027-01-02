import Foundation

extension BrowserCommand {
    package var libraryDestination: LibrarySection? {
        switch self {
        case .downloads: .downloads
        case .media: .media
        case .spaces: .spaces
        case .archive: .archived
        default: nil
        }
    }
}

package struct CommandAction: Equatable, Sendable {
    package enum Target: Hashable, Sendable {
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

    package let target: Target
    package let title: String
    package let category: String
    package let shortcut: String?
    package let unavailable: String?
    private let name: String
    private let search: String

    package init(
        _ target: Target, _ title: String, category: String = "Command",
        keywords: String = "", shortcut: String? = nil, unavailable: String? = nil
    ) {
        self.target = target
        self.title = title
        self.category = category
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

    package static func matches(_ actions: [Self], query: String) -> [Self] {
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

    package static func browser(
        _ command: BrowserCommand, state: BrowserMenuState, shortcutLabels: [String],
        title: String? = nil, restriction: String? = nil
    ) -> Self? {
        guard !BrowserCommand.legacySpaceEditorCommands.contains(command) else { return nil }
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
        let section = command.libraryDestination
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
        let keywords = [command.title, aliases, section == nil ? "" : "open drawer"] + shortcutLabels
        return Self(
            .command(command), title ?? section?.rawValue ?? status.title ?? command.title,
            category: section == nil ? "Command" : "Library",
            keywords: keywords.joined(separator: " "), shortcut: shortcutLabels.first, unavailable: reason)
    }

    package static func settings(account: ManagedServiceStatus = .excluded) -> [Self] {
        settingsActions.filter { action in
            guard case .settings(let section) = action.target else { return false }
            return section.isAvailable(account: account)
        }
    }

    private static let settingsActions: [Self] = SettingsSection.allCases.map { section in
        let aliases: String =
            switch section {
            case .general: "default browser sidebar language appearance tab switcher ctrl tab gallery recent tabs"
            case .privacy:
                "ad blocker tracking cookies transparency armor content blocking site protection manage exceptions for individual sites"
            case .profiles: "search engines"
            case .autofill: "save passwords addresses payments"
            case .links: "traffic control website profiles quick view glance routing"
            case .advanced: "remote debugging developer import export backup restore"
            case .icon: "app icon"
            case .shortcuts: "hotkeys keybindings keyboard"
            default: ""
            }
        return Self(
            .settings(section), section.rawValue, category: "Aven Settings",
            keywords: "\(aliases) \(section.summary ?? "")")
    }

    // Clients offer supported routes. Free text only becomes a search parameter.
    package static let chromium: [Self] = {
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
                .chromium("chrome://settings/" + path), title, category: "Chromium Settings",
                keywords: "chrome settings \(keywords)" + (path.hasPrefix("content/") ? " site permissions" : ""))
        }
    }()

    package static func siteSettings(for tab: AvenTab?) -> Self {
        let hasSite = tab.flatMap { PageActionPresentation.siteSettingsURL(for: $0.url) } != nil
        return Self(
            .siteSettings, "Settings for This Site", category: "Site",
            keywords: "permissions", unavailable: hasSite ? nil : "Open a website first")
    }

    package static func settingsSearch(_ query: String) -> Self? {
        let lower = query.lowercased()
        guard let prefix = ["chrome settings ", "chromium settings ", "settings "].first(where: lower.hasPrefix)
        else { return nil }
        let text = query.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var components = URLComponents(string: "chrome://settings/") else { return nil }
        components.queryItems = [URLQueryItem(name: "search", value: text)]
        guard let url = components.string else { return nil }
        return Self(
            .chromium(url), "Search Chromium settings for “\(text)”", category: "Chromium Settings"
        )
    }
}

package enum CommandCatalogRow: Equatable {
    case folio(UUID, String)
    case destination(CommandBarResult)
    case action(CommandAction)
    case browse(String)

    private var result: CommandBarResult? {
        guard case .destination(let item) = self else { return nil }
        return item
    }

    package static func providerForTab(_ selected: Self?, rows: [Self], input: NavigationInput?) -> SearchProvider? {
        selected?.result?.providerForTab(in: rows.compactMap(\.result), input: input)
    }

    // Keep local documents distinct from page destinations. The host supplies only
    // display names and IDs, never drawing bytes or the tab's placeholder URL.
    package static func insertingFolios(
        _ matches: [(id: UUID, name: String)], in destinations: [Self], first: Bool
    ) -> [Self] {
        var rows = destinations
        let folios = matches.map { Self.folio($0.id, $0.name) }
        rows.removeAll {
            if case .destination(.tab(let tab)) = $0 { return matches.contains { $0.id == tab.folioID } }
            return false
        }
        let index =
            rows.firstIndex { row in
                switch row {
                case .destination(.navigation), .destination(.tab), .destination(.provider): false
                default: true
                }
            } ?? rows.endIndex
        rows.insert(contentsOf: folios, at: first ? 0 : index)
        return rows
    }

    package static func commandQuery(_ query: String, enabled: Bool) -> String? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, text.first == ">" else { return nil }
        return text.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package static func rows(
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
