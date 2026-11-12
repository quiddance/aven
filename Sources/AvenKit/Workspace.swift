import AppKit

public struct AvenProfile: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String?
    public var preferences: ProfilePreferences?
    public init(id: UUID = UUID(), name: String, icon: String? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
    }
    private enum CodingKeys: String, CodingKey { case id, name, icon, preferences }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id); name = try values.decode(String.self, forKey: .name)
        icon = (try? values.decode(String.self, forKey: .icon)).flatMap { $0.count == 1 ? $0 : nil }
        preferences = try? values.decode(ProfilePreferences.self, forKey: .preferences)
    }
}

public struct AvenTab: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var url: URL {
        didSet {
            // Older workspaces saved the name without recording its page.
            if !pinned, customTitle != nil, customTitleURL == nil,
                Self.comparableURL(url) != Self.comparableURL(oldValue)
            {
                customTitleURL = oldValue
            }
        }
    }
    public var title: String
    public var pinned: Bool
    public var pinnedURL: URL?
    public var pinnedTitle: String?
    public var folderID: UUID?
    public var essential: Bool?
    public var customTitle: String?
    var customTitleURL: URL?
    public var icon: String?
    public var faviconData: Data?
    public var muted: Bool?
    public var profileID: UUID?
    var pendingWebNavigation: Bool?
    public var lastVisitedAt: Date?
    public var isEssential: Bool { essential == true }
    public var isAwayFromPinnedURL: Bool {
        guard pinned, let pinnedURL else { return false }
        return Self.comparableURL(url) != Self.comparableURL(pinnedURL)
    }
    var activeCustomTitle: String? {
        if let customTitleURL, Self.comparableURL(url) != Self.comparableURL(customTitleURL) {
            return nil
        }
        return customTitle
    }
    public var displayTitle: String {
        activeCustomTitle ?? (pinned && !isAwayFromPinnedURL ? pinnedTitle ?? title : title)
    }
    public init(id: UUID = UUID(), url: URL, title: String = "New Tab", pinned: Bool = false) {
        self.id = id; self.url = url; self.title = title; self.pinned = pinned
        self.pinnedURL = pinned ? url : nil
        self.pinnedTitle = pinned ? title : nil
    }

    private static func comparableURL(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { return url }
        parts.scheme = scheme
        parts.host = parts.host?.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        return parts.url ?? url
    }
}

public struct AvenFolder: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var collapsed = false
    public var icon = "📁"
    public init(name: String) { self.name = name }
    private enum CodingKeys: String, CodingKey { case id, name, collapsed, icon }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        collapsed = try values.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        icon = try values.decodeIfPresent(String.self, forKey: .icon) ?? "📁"
    }
}

public struct AvenSpace: Codable, Identifiable, Equatable, Sendable {
    public static let essentialsLimit = 12
    public var id: UUID
    public var name: String
    public var symbol: String
    public var themeColor: String?
    public var theme: SpaceTheme?
    public var profileID: UUID
    public var tabs: [AvenTab]
    public var selectedTabID: UUID?
    public var folders: [AvenFolder] = []
    public var pinsCollapsed = false
    public var splits: [AvenSplit] = []
    public init(id: UUID = UUID(), name: String, symbol: String = "circle.fill", profileID: UUID) {
        self.id = id; self.name = name; self.symbol = symbol; self.profileID = profileID
        tabs = []; selectedTabID = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, symbol, themeColor, theme, profileID, tabs, selectedTabID, folders, pinsCollapsed
        case splits
    }
    private enum LegacySplitKeys: String, CodingKey { case splitTabIDs, splitLayout }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        symbol = try values.decode(String.self, forKey: .symbol)
        themeColor = try values.decodeIfPresent(String.self, forKey: .themeColor)
        theme = try values.decodeIfPresent(SpaceTheme.self, forKey: .theme)
        profileID = try values.decode(UUID.self, forKey: .profileID)
        tabs = try values.decode([AvenTab].self, forKey: .tabs)
        selectedTabID = try values.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        folders = try values.decodeIfPresent([AvenFolder].self, forKey: .folders) ?? []
        pinsCollapsed = (try? values.decode(Bool.self, forKey: .pinsCollapsed)) ?? false
        if let saved = try values.decodeIfPresent([AvenSplit].self, forKey: .splits) {
            splits = saved
        } else {
            let legacy = try decoder.container(keyedBy: LegacySplitKeys.self)
            if let ids = try legacy.decodeIfPresent([UUID].self, forKey: .splitTabIDs), let anchor = ids.first {
                let layout = try legacy.decodeIfPresent(SplitLayout.self, forKey: .splitLayout)
                splits = [AvenSplit(tabIDs: ids, layout: layout ?? .automatic(tileCount: ids.count), anchor: anchor)]
            }
        }
    }
}

public struct ArchivedTab: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var tab: AvenTab
    public var spaceID: UUID
    public var profileID: UUID
    public var closedAt = Date()
}

public enum LibrarySection: String, CaseIterable, Identifiable, Sendable {
    case media = "Media", downloads = "Downloads", spaces = "Spaces", archived = "Archived Tabs"
    public var id: String { rawValue }
}

public enum SidebarPosition: String, Codable, Sendable { case left, right }

struct TabNavigation: Codable, Equatable, Sendable {
    let urls: [String]
    let selectedIndex: Int

    init?(snapshot: [String: Any]) {
        guard let urls = snapshot["urls"] as? [String], let selectedIndex = snapshot["selectedIndex"] as? Int else {
            return nil
        }
        self.urls = urls
        self.selectedIndex = selectedIndex
        guard isValid else { return nil }
    }

    var isValid: Bool {
        (2...49).contains(urls.count) && urls.indices.contains(selectedIndex) && urls.allSatisfy { address in
            guard address.utf8.count <= 8192, let url = URLComponents(string: address) else { return false }
            return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                && url.host?.isEmpty == false && url.user == nil && url.password == nil
        }
    }

    func matches(_ url: URL) -> Bool { urls.indices.contains(selectedIndex) && urls[selectedIndex] == url.absoluteString }
}

public struct Workspace: Codable, Equatable, Sendable {
    public static let defaultBackgroundOpacity = 0.45
    public var version = 1
    public var profiles: [AvenProfile]
    public var spaces: [AvenSpace]
    public var selectedSpaceID: UUID
    public var archivedTabs: [ArchivedTab]?
    public var sidebarPosition: SidebarPosition?
    public var sidebarVisible: Bool?
    public var shortcutOverrides: [String: ShortcutOverride]?
    public var backgroundOpacity: Double?
    public var preferences: BrowserPreferences?
    public var websiteProfiles: [String: UUID]?
    public var glances: [GlanceRecord]?
    var tabNavigation: [UUID: TabNavigation]?
    public var regularWindowStates: [RegularWindowState]?
    public var primaryWindowFrame: CGRect?
    public var primaryWindowHidden: Bool?
    public internal(set) var onboardingPending: Bool?
    var onboardingIntroSeen: Bool?

    public init() {
        let profile = AvenProfile(name: "Personal")
        let space = AvenSpace(name: "Personal", symbol: "house.fill", profileID: profile.id)
        profiles = [profile]; spaces = [space]; selectedSpaceID = space.id
    }

    private enum CodingKeys: String, CodingKey {
        case version, profiles, spaces, selectedSpaceID, archivedTabs, sidebarPosition, sidebarVisible
        case shortcutOverrides, backgroundOpacity, preferences, glances, onboardingPending, onboardingIntroSeen, tabNavigation
        case regularWindowStates, primaryWindowFrame, primaryWindowHidden, websiteProfiles
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        profiles = try values.decode([AvenProfile].self, forKey: .profiles)
        spaces = try values.decode([AvenSpace].self, forKey: .spaces)
        selectedSpaceID = try values.decode(UUID.self, forKey: .selectedSpaceID)
        archivedTabs = try values.decodeIfPresent([ArchivedTab].self, forKey: .archivedTabs)
        sidebarPosition = try values.decodeIfPresent(SidebarPosition.self, forKey: .sidebarPosition)
        sidebarVisible = try values.decodeIfPresent(Bool.self, forKey: .sidebarVisible)
        // Shortcut preferences must never prevent valid tabs and profiles from being restored.
        shortcutOverrides = try? values.decode([String: ShortcutOverride].self, forKey: .shortcutOverrides)
        preferences = try? values.decode(BrowserPreferences.self, forKey: .preferences)
        let profileIDs = Set(profiles.map(\.id))
        websiteProfiles = (try? values.decode([String: UUID].self, forKey: .websiteProfiles))?.filter {
            WebsiteProfile.host(from: $0.key) == $0.key && profileIDs.contains($0.value)
        }
        onboardingPending = try? values.decode(Bool.self, forKey: .onboardingPending)
        onboardingIntroSeen = try? values.decode(Bool.self, forKey: .onboardingIntroSeen)
        glances = try values.decodeIfPresent([GlanceRecord].self, forKey: .glances)
        tabNavigation = (try? values.decode([UUID: TabNavigation].self, forKey: .tabNavigation))?
            .filter { $0.value.isValid }
        regularWindowStates = try? values.decode([RegularWindowState].self, forKey: .regularWindowStates)
        primaryWindowFrame = try? values.decode(CGRect.self, forKey: .primaryWindowFrame)
        primaryWindowHidden = try? values.decode(Bool.self, forKey: .primaryWindowHidden)
        backgroundOpacity = (try? values.decode(Double.self, forKey: .backgroundOpacity)).flatMap {
            $0.isFinite && (0...1).contains($0) ? $0 : nil
        }
    }

    public func validate() throws {
        guard version == 1, !profiles.isEmpty, !spaces.isEmpty,
            profiles.allSatisfy({ $0.icon == nil || $0.icon?.count == 1 }),
            backgroundOpacity.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
            Set(profiles.map(\.id)).count == profiles.count,
            Set(spaces.map(\.id)).count == spaces.count,
            spaces.contains(where: { $0.id == selectedSpaceID })
        else { throw WorkspaceError.invalid }
        let profileIDs = Set(profiles.map(\.id))
        guard (websiteProfiles ?? [:]).allSatisfy({
            WebsiteProfile.host(from: $0.key) == $0.key && profileIDs.contains($0.value)
        }) else { throw WorkspaceError.invalid }
        let archived = archivedTabs ?? []
        guard Set(archived.map(\.id)).count == archived.count,
              archived.allSatisfy({ profileIDs.contains($0.profileID) && !$0.tab.pinned && NavigationInput.isAllowed($0.tab.url) }) else { throw WorkspaceError.invalid }
        guard (glances ?? []).allSatisfy({ profileIDs.contains($0.profileID) && NavigationInput.isAllowed($0.url) }),
              Set((glances ?? []).map(\.id)).count == (glances ?? []).count,
              (preferences?.trafficRules ?? []).allSatisfy({ !$0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw WorkspaceError.invalid }
        let tabs = spaces.flatMap(\.tabs)
        guard Set(tabs.map(\.id)).count == tabs.count,
            (tabs + archived.map(\.tab)).allSatisfy({ $0.profileID.map(profileIDs.contains) ?? true })
        else { throw WorkspaceError.invalid }
        for space in spaces {
            let folderIDs = Set(space.folders.map(\.id))
            let splitMembers = space.splits.flatMap(\.tabIDs)
            let validSplits = Set(space.splits.map(\.id)).count == space.splits.count
                && Set(splitMembers).count == splitMembers.count
                && Set(splitMembers).isSubset(of: Set(space.tabs.map(\.id)))
                && space.splits.allSatisfy { split in
                    split.tabIDs.count == split.layout.tileCount && split.tabIDs.contains(split.anchor)
                }
            guard profileIDs.contains(space.profileID), space.theme?.isValid != false,
                  space.themeColor == nil || space.themeColor?.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil,
                  folderIDs.count == space.folders.count,
                  space.folders.allSatisfy({ $0.icon.count == 1 }),
                  space.tabs.allSatisfy({ !$0.isEssential || ($0.pinned && $0.folderID == nil) }),
                  space.tabs.allSatisfy({ $0.icon == nil || $0.icon?.count == 1 }),
                  validSplits,
                  space.tabs.allSatisfy({ tab in tab.folderID.map { tab.pinned && folderIDs.contains($0) } ?? true }),
                  space.selectedTabID == nil || space.tabs.contains(where: { $0.id == space.selectedTabID }),
                  space.tabs.allSatisfy({ NavigationInput.isAllowed($0.url) && ($0.pinnedURL.map(NavigationInput.isAllowed) ?? true) }) else { throw WorkspaceError.invalid }
        }
    }

    public static func load(from url: URL, migrateURLCredentials: Bool = false) throws -> Workspace {
        guard FileManager.default.fileExists(atPath: url.path) else { return Workspace() }
        var workspace = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url))
        let changed = workspace.removeURLCredentials()
        try workspace.validate()
        // Keep the sanitized workspace usable if the original file cannot be rewritten.
        if changed && migrateURLCredentials { try? workspace.save(to: url) }
        return workspace
    }

    public func save(to url: URL, includeSessionHistory: Bool = true) throws {
        var workspace = self
        workspace.removeURLCredentials()
        try workspace.validate()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !includeSessionHistory {
            workspace.tabNavigation = nil
            workspace.regularWindowStates = nil
            workspace.primaryWindowFrame = nil
            workspace.primaryWindowHidden = nil
        }
        let data = try JSONEncoder().encode(workspace)
        try data.write(to: url, options: .atomic)
    }

    @discardableResult
    mutating func removeURLCredentials() -> Bool {
        var changed = false
        func strip(_ url: URL) -> URL {
            let safe = NavigationInput.withoutCredentials(url)
            if safe != url { changed = true }
            return safe
        }
        func stripTab(_ tab: inout AvenTab) {
            let safe = strip(tab.url)
            if safe != tab.url { tab.url = safe }
            tab.pinnedURL = tab.pinnedURL.map(strip)
            tab.customTitleURL = tab.customTitleURL.map(strip)
        }
        for si in spaces.indices {
            for ti in spaces[si].tabs.indices { stripTab(&spaces[si].tabs[ti]) }
        }
        if var archive = archivedTabs {
            for index in archive.indices { stripTab(&archive[index].tab) }
            archivedTabs = archive
        }
        if var windows = glances {
            for index in windows.indices { windows[index].url = strip(windows[index].url) }
            glances = windows
        }
        return changed
    }
}

public enum WorkspaceError: Error { case invalid }

public enum NavigationInput: Equatable {
    case page(URL)
    case search(URL)
    case application(URL, handler: URL)

    public static func withoutCredentials(_ url: URL) -> URL {
        let scheme = url.scheme?.lowercased()
        if scheme == "view-source", let inner = URL(string: String(url.absoluteString.dropFirst("view-source:".count))) {
            let safe = withoutCredentials(inner)
            return safe == inner ? url : URL(string: "view-source:" + safe.absoluteString) ?? safe
        }
        guard scheme == "http" || scheme == "https",
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.user != nil || parts.password != nil
        else { return url }
        parts.user = nil
        parts.password = nil
        return parts.url ?? URL(string: "about:blank")!
    }

    public static func isAllowed(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if ["https", "http", "chrome", "chrome-untrusted", "devtools"].contains(scheme) {
            return url.host?.isEmpty == false
        }
        if scheme == "file" { return url.path.hasPrefix("/") }
        if scheme == "view-source", let source = URL(string: String(url.absoluteString.dropFirst("view-source:".count))) {
            return ["http", "https", "file"].contains(source.scheme?.lowercased() ?? "") && isAllowed(source)
        }
        return url.absoluteString == "about:blank"
    }

    public static func resolve(_ text: String,
                               searchEngine: SearchEngine = .duckDuckGo,
                               applicationForURL: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }) -> NavigationInput? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var containsSchemelessPassword = false
        if !text.contains("://"), !text.contains(where: \.isWhitespace) {
            let authority = String(text.prefix { !"/?#".contains($0) }).lowercased()
            let octets = authority.split(separator: ":", maxSplits: 1).first?.split(separator: ".", omittingEmptySubsequences: false) ?? []
            let ipv4 = octets.count == 4 && octets.allSatisfy { Int($0).map { (0...255).contains($0) } == true }
            let local = authority == "localhost" || authority.hasPrefix("localhost:") || authority.hasPrefix("[")
                || ipv4
            if authority.contains(".") || local,
               let url = URL(string: (local ? "http://" : "https://") + text), isAllowed(url) {
                if url.user == nil && url.password == nil { return .page(url) }
                containsSchemelessPassword = url.password != nil
            }
        }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased() {
            if isAllowed(url) { return .page(url) }
            if ["javascript", "data", "vbscript", "http", "https", "chrome", "chrome-untrusted", "devtools", "file", "view-source", "about"].contains(scheme) { return nil }
            if let handler = applicationForURL(url) { return .application(url, handler: handler) }
            if text.contains("://") { return nil }
        }
        return containsSchemelessPassword ? nil : .search(searchEngine.url(text))
    }
}
