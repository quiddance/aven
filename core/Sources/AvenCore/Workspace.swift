import Foundation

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
        icon = (try? values.decode(String.self, forKey: .icon)).flatMap { SpaceSymbols.accepts($0) ? $0 : nil }
        preferences = try? values.decode(ProfilePreferences.self, forKey: .preferences)
    }
}

public struct AvenTab: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    // Visual relationship only. Back navigation uses BrowserSession's live opener.
    package var connectionID: UUID?
    public var url: URL {
        didSet {
            if url != oldValue { pickedLocalFile = nil }
            // Older workspaces saved the name without recording its page.
            if !pinned, customTitle != nil, customTitleURL == nil,
                Self.comparableURL(url) != Self.comparableURL(oldValue)
            {
                customTitleURL = oldValue
            }
        }
    }
    // Native-only destination. Local documents and their tabs never enter a workspace snapshot.
    package var folioID: UUID?
    public var title: String
    public var pinned: Bool
    public var pinnedURL: URL?
    public var pinnedTitle: String?
    public var folderID: UUID?
    public var essential: Bool?
    package var essentialLink: EssentialLink?
    package var localEssentialSlot: Int?
    public var customTitle: String?
    package var customTitleURL: URL?
    public var icon: String?
    public var faviconData: Data?
    public var muted: Bool?
    public var profileID: UUID?
    package var pendingWebNavigation: Bool?
    // Copying a tab or switching profiles must not transfer a file selection.
    private struct PickedFile: Codable, Equatable, Sendable {
        let tab: UUID
        let profile: UUID
        let address: String
    }
    private var pickedLocalFile: PickedFile?

    package mutating func recordFileSelection(in profile: UUID) {
        guard url.isFileURL else { return }
        pickedLocalFile = PickedFile(tab: id, profile: profile, address: url.absoluteString)
    }

    package func hasFileSelection(in spaceProfile: UUID) -> Bool {
        guard let file = pickedLocalFile, url.isFileURL else { return false }
        return file.tab == id && file.profile == (profileID ?? spaceProfile) && file.address == url.absoluteString
    }

    public var lastVisitedAt: Date?
    public var liveItem: LiveFolderItem?
    public var essentialPreview: EssentialPreviewSettings?
    public var keepsSourceProfile: Bool?
    public var isEssential: Bool { essential == true }
    public var isAwayFromPinnedURL: Bool {
        guard pinned, let pinnedURL else { return false }
        return Self.comparableURL(url) != Self.comparableURL(pinnedURL)
    }
    package var activeCustomTitle: String? {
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
    public var parentID: UUID?
    public var live: LiveFolderSource?
    public init(name: String) { self.name = name }
    static func validIcon(_ value: String) -> Bool {
        SpaceSymbols.accepts(value)
    }
    private enum CodingKeys: String, CodingKey { case id, name, collapsed, icon, parentID, live }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        collapsed = try values.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        icon = try values.decodeIfPresent(String.self, forKey: .icon) ?? "📁"
        parentID = try values.decodeIfPresent(UUID.self, forKey: .parentID)
        live = try values.decodeIfPresent(LiveFolderSource.self, forKey: .live)
    }
}

public struct AvenSpace: Codable, Identifiable, Equatable, Sendable {
    package func usesProfile(_ profile: UUID) -> Bool {
        profileID == profile || tabs.contains { $0.profileID == profile }
    }

    public static let essentialsLimit = 12
    public var id: UUID
    public var name: String
    public var symbol: String
    public var themeColor: String?
    public var theme: SpaceTheme?
    public var profileID: UUID
    public var protection: SpaceProtectionSettings?
    public var dynamicEssentials: DynamicEssentialPreferences? = .init()
    public var tabs: [AvenTab] { didSet { prunePinnedOrder() } }
    public var selectedTabID: UUID?
    public var folders: [AvenFolder] = [] { didSet { prunePinnedOrder() } }
    public var pinnedOrder: [PinnedItem]?
    public var nestedOrder: [PinnedItem]?
    public var pinsCollapsed = false
    public var splits: [AvenSplit] = []
    public init(id: UUID = UUID(), name: String, symbol: String = "circle.fill", profileID: UUID) {
        self.id = id; self.name = name; self.symbol = symbol; self.profileID = profileID
        tabs = []; selectedTabID = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, symbol, themeColor, theme, profileID, tabs, selectedTabID, folders, pinsCollapsed
        case splits, protection, pinnedOrder, nestedOrder, dynamicEssentials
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
        protection = try values.decodeIfPresent(SpaceProtectionSettings.self, forKey: .protection)
        dynamicEssentials = try values.decodeIfPresent(DynamicEssentialPreferences.self, forKey: .dynamicEssentials)
        tabs = try values.decode([AvenTab].self, forKey: .tabs)
        selectedTabID = try values.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        folders = try values.decodeIfPresent([AvenFolder].self, forKey: .folders) ?? []
        pinsCollapsed = (try? values.decode(Bool.self, forKey: .pinsCollapsed)) ?? false
        pinnedOrder = try values.decodeIfPresent([PinnedItem].self, forKey: .pinnedOrder)
        nestedOrder = try values.decodeIfPresent([PinnedItem].self, forKey: .nestedOrder)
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

    package init(id: UUID = UUID(), tab: AvenTab, spaceID: UUID, profileID: UUID, closedAt: Date = Date()) {
        self.id = id
        self.tab = tab
        self.spaceID = spaceID
        self.profileID = profileID
        self.closedAt = closedAt
    }
}

public enum LibrarySection: String, CaseIterable, Identifiable, Sendable {
    case media = "Media", downloads = "Downloads", spaces = "Spaces", folios = "Folios", archived = "Archived Tabs"
    public var id: String { rawValue }
}

public enum SidebarPosition: String, Codable, Sendable { case left, right }

package struct TabNavigation: Codable, Equatable, Sendable {
    package let urls: [String]
    package let selectedIndex: Int

    package init?(snapshot: [String: Any]) {
        guard let urls = snapshot["urls"] as? [String], let selectedIndex = snapshot["selectedIndex"] as? Int else {
            return nil
        }
        self.urls = urls
        self.selectedIndex = selectedIndex
        guard isValid else { return nil }
    }

    package var isValid: Bool {
        (2...49).contains(urls.count) && urls.indices.contains(selectedIndex)
            && urls.allSatisfy { address in
                guard address.utf8.count <= 8192, let url = URLComponents(string: address) else { return false }
                return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                    && url.host?.isEmpty == false && url.user == nil && url.password == nil
            }
    }

    package func matches(_ url: URL) -> Bool {
        urls.indices.contains(selectedIndex) && urls[selectedIndex] == url.absoluteString
    }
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
    public var platformShortcutOverrides: [String: [String: ShortcutOverride]]?
    public var mobileShortcutOverrides: [String: ShortcutOverride]?
    public var backgroundOpacity: Double?
    public var preferences: BrowserPreferences?
    public var websiteProfiles: [String: UUID]?
    public var glances: [GlanceRecord]?
    package var tabNavigation: [UUID: TabNavigation]?
    package var unsealedSpaces = Set<UUID>()
    // Preserve gaps between visible rules while other Spaces remain sealed. Never encoded.
    var partialTrafficOrder: [UUID: ProtectedSpacePayload.RulePosition] = [:]
    package var webKitNavigation: [UUID: WebKitNavigationTrail]?
    package var mobileExtensionInstallations: [MobileExtensionInstallation]?
    public var regularWindowStates: [RegularWindowState]?
    public var primaryWindowPlacement: WindowPlacement?
    public var primaryWindowHidden: Bool?
    public package(set) var onboardingPending: Bool?
    package var onboardingIntroSeen: Bool?

    public init() {
        let profile = AvenProfile(name: "Personal")
        let space = AvenSpace(name: "Personal", symbol: "house.fill", profileID: profile.id)
        profiles = [profile]; spaces = [space]; selectedSpaceID = space.id
    }

    private enum CodingKeys: String, CodingKey {
        case version, profiles, spaces, selectedSpaceID, archivedTabs, sidebarPosition, sidebarVisible
        case shortcutOverrides, platformShortcutOverrides, backgroundOpacity, preferences, glances, onboardingPending,
            onboardingIntroSeen,
            tabNavigation
        case mobileShortcutOverrides, webKitNavigation, mobileExtensionInstallations
        case regularWindowStates, primaryWindowPlacement = "primaryWindowFrame", primaryWindowHidden, websiteProfiles
    }

    public func encode(to encoder: Encoder) throws {
        guard unsealedSpaces.isEmpty else { throw WorkspaceError.invalid }
        if spaces.contains(where: { $0.tabs.contains { $0.folioID != nil } }) {
            try excludingLocalFolios().encode(to: encoder)
            return
        }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(profiles, forKey: .profiles)
        try values.encode(spaces, forKey: .spaces)
        try values.encode(selectedSpaceID, forKey: .selectedSpaceID)
        try values.encodeIfPresent(archivedTabs, forKey: .archivedTabs)
        try values.encodeIfPresent(sidebarPosition, forKey: .sidebarPosition)
        try values.encodeIfPresent(sidebarVisible, forKey: .sidebarVisible)
        try values.encodeIfPresent(shortcutOverrides, forKey: .shortcutOverrides)
        let shortcuts =
            platformShortcutOverrides
            ?? shortcutOverrides.map { [ShortcutPlatform.current.rawValue: $0] }
        try values.encodeIfPresent(shortcuts, forKey: .platformShortcutOverrides)
        try values.encodeIfPresent(mobileShortcutOverrides, forKey: .mobileShortcutOverrides)
        try values.encodeIfPresent(webKitNavigation, forKey: .webKitNavigation)
        try values.encodeIfPresent(mobileExtensionInstallations, forKey: .mobileExtensionInstallations)
        try values.encodeIfPresent(backgroundOpacity, forKey: .backgroundOpacity)
        try values.encodeIfPresent(preferences, forKey: .preferences)
        try values.encodeIfPresent(websiteProfiles, forKey: .websiteProfiles)
        try values.encodeIfPresent(glances, forKey: .glances)
        try values.encodeIfPresent(tabNavigation, forKey: .tabNavigation)
        try values.encodeIfPresent(regularWindowStates, forKey: .regularWindowStates)
        try values.encodeIfPresent(primaryWindowPlacement, forKey: .primaryWindowPlacement)
        try values.encodeIfPresent(primaryWindowHidden, forKey: .primaryWindowHidden)
        try values.encodeIfPresent(onboardingPending, forKey: .onboardingPending)
        try values.encodeIfPresent(onboardingIntroSeen, forKey: .onboardingIntroSeen)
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
        platformShortcutOverrides = try? values.decode(
            [String: [String: ShortcutOverride]].self, forKey: .platformShortcutOverrides)
        mobileShortcutOverrides = try? values.decode([String: ShortcutOverride].self, forKey: .mobileShortcutOverrides)
        preferences = try? values.decode(BrowserPreferences.self, forKey: .preferences)
        let profileIDs = Set(profiles.map(\.id))
        websiteProfiles = (try? values.decode([String: UUID].self, forKey: .websiteProfiles))?.filter {
            WebsiteProfile.host(from: $0.key) == $0.key && profileIDs.contains($0.value)
        }
        mobileExtensionInstallations =
            (try? values.decode(
                [MobileExtensionInstallation].self, forKey: .mobileExtensionInstallations))?
            .filter { profileIDs.contains($0.profile) }
        if let installations = mobileExtensionInstallations, Set(installations.map(\.id)).count != installations.count {
            mobileExtensionInstallations = nil
        }
        onboardingPending = try? values.decode(Bool.self, forKey: .onboardingPending)
        onboardingIntroSeen = try? values.decode(Bool.self, forKey: .onboardingIntroSeen)
        glances = try values.decodeIfPresent([GlanceRecord].self, forKey: .glances)
        tabNavigation = (try? values.decode([UUID: TabNavigation].self, forKey: .tabNavigation))?
            .filter { $0.value.isValid }
        webKitNavigation = (try? values.decode([UUID: WebKitNavigationTrail].self, forKey: .webKitNavigation))?
            .filter { $0.value.isValid }
        regularWindowStates = try? values.decode([RegularWindowState].self, forKey: .regularWindowStates)
        primaryWindowPlacement = try? values.decode(WindowPlacement.self, forKey: .primaryWindowPlacement)
        primaryWindowHidden = try? values.decode(Bool.self, forKey: .primaryWindowHidden)
        backgroundOpacity = (try? values.decode(Double.self, forKey: .backgroundOpacity)).flatMap {
            $0.isFinite && (0...1).contains($0) ? $0 : nil
        }
        migrateSmartFeatures()
        for index in profiles.indices where profiles[index].preferences?.pinnedExtensionIDs.isEmpty == false {
            let profile = profiles[index].id
            let owners = spaces.filter { $0.usesProfile(profile) }
            profiles[index].preferences?.migrateExtensionPins(to: owners.map(\.id))
        }
    }

    public func validate() throws {
        guard (1...3).contains(version), !profiles.isEmpty, !spaces.isEmpty,
            version >= 2 || spaces.allSatisfy({ $0.protection == nil }),
            profiles.allSatisfy({ $0.icon.map(SpaceSymbols.accepts) ?? true }),
            backgroundOpacity.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
            Set(profiles.map(\.id)).count == profiles.count,
            Set(spaces.map(\.id)).count == spaces.count,
            spaces.contains(where: { $0.id == selectedSpaceID })
        else { throw WorkspaceError.invalid }
        try validateProtectedProfiles()
        let profileIDs = Set(profiles.map(\.id))
        guard
            (websiteProfiles ?? [:]).allSatisfy({
                WebsiteProfile.host(from: $0.key) == $0.key && profileIDs.contains($0.value)
            })
        else { throw WorkspaceError.invalid }
        let archived = archivedTabs ?? []
        guard Set(archived.map(\.id)).count == archived.count,
            archived.allSatisfy({
                profileIDs.contains($0.profileID) && !$0.tab.pinned && NavigationInput.isAllowed($0.tab.url)
            })
        else { throw WorkspaceError.invalid }
        guard (glances ?? []).allSatisfy({ profileIDs.contains($0.profileID) && NavigationInput.isAllowed($0.url) }),
            Set((glances ?? []).map(\.id)).count == (glances ?? []).count,
            (preferences?.trafficRules ?? []).allSatisfy({
                !$0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            })
        else { throw WorkspaceError.invalid }
        let tabs = spaces.flatMap(\.tabs)
        let liveViews = spaces.flatMap { $0.folders.filter { $0.live != nil }.map(\.id) }
        var connections = [UUID: UUID]()
        for profile in profiles {
            let sources = profile.preferences?.liveFolderSources ?? []
            guard Set(sources.map(\.connectionID)).count == sources.count else { throw WorkspaceError.invalid }
            for source in sources {
                guard source.isValid, source.profileID == profile.id,
                    connections[source.connectionID] == nil || connections[source.connectionID] == profile.id
                else { throw WorkspaceError.invalid }
                connections[source.connectionID] = profile.id
            }
        }
        for space in spaces {
            for source in space.folders.compactMap(\.live) {
                guard source.profileID == nil || source.profileID == space.profileID,
                    connections[source.connectionID] == nil || connections[source.connectionID] == space.profileID
                else { throw WorkspaceError.invalid }
                connections[source.connectionID] = space.profileID
            }
        }
        guard Set(tabs.map(\.id)).count == tabs.count,
            Set(liveViews).count == liveViews.count,
            (tabs + archived.map(\.tab)).allSatisfy({ $0.profileID.map(profileIDs.contains) ?? true })
        else { throw WorkspaceError.invalid }
        for space in spaces {
            let folderIDs = Set(space.folders.map(\.id))
            let splitMembers = space.splits.flatMap(\.tabIDs)
            let validSplits =
                Set(space.splits.map(\.id)).count == space.splits.count
                && Set(splitMembers).count == splitMembers.count
                && Set(splitMembers).isSubset(of: Set(space.tabs.map(\.id)))
                && space.splits.allSatisfy { split in
                    split.tabIDs.count == split.layout.tileCount && split.tabIDs.contains(split.anchor)
                        && split.sizing?.isValid(for: split.layout) != false
                }
            guard profileIDs.contains(space.profileID), space.theme?.isValid != false,
                space.dynamicEssentials?.isValid != false,
                space.themeColor == nil
                    || space.themeColor?.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil,
                folderIDs.count == space.folders.count, space.hasValidFolderTree,
                space.pinnedOrder.map({
                    Set($0).count == $0.count && Set($0).isSubset(of: Set(space.rootPinMembers))
                }) ?? true,
                space.folders.allSatisfy({ AvenFolder.validIcon($0.icon) }),
                space.folders.allSatisfy({ folder in
                    folder.live.map { $0.isValid && $0.service.rawValue == folder.name } ?? true
                }),
                Set(space.folders.compactMap { $0.live?.service }).count
                    == space.folders.filter({ $0.live != nil }).count,
                space.tabs.allSatisfy({ !$0.isEssential || ($0.pinned && $0.folderID == nil) }),
                space.tabs.allSatisfy({ $0.icon.map(SpaceSymbols.accepts) ?? true }),
                validSplits, space.hasValidEssentialLinks,
                space.tabs.allSatisfy({ tab in tab.folderID.map { tab.pinned && folderIDs.contains($0) } ?? true }),
                space.tabs.allSatisfy({ tab in
                    guard let item = tab.liveItem else {
                        return !space.folders.contains { $0.id == tab.folderID && $0.live != nil }
                    }
                    return item.isValid && tab.pinned && !tab.isEssential
                        && (tab.profileID == nil || tab.profileID == space.profileID)
                        && space.folders.contains { $0.id == tab.folderID && $0.live != nil }
                }),
                space.selectedTabID == nil || space.tabs.contains(where: { $0.id == space.selectedTabID }),
                space.tabs.allSatisfy({
                    NavigationInput.isAllowed($0.url) && ($0.pinnedURL.map(NavigationInput.isAllowed) ?? true)
                })
            else { throw WorkspaceError.invalid }
        }
    }

    @discardableResult
    package mutating func removeURLCredentials() -> Bool {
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
            var tabs = spaces[si].tabs
            for ti in tabs.indices { stripTab(&tabs[ti]) }
            // A metadata-only pass must not prune saved order before validation.
            if tabs != spaces[si].tabs {
                let root = spaces[si].pinnedOrder
                let nested = spaces[si].nestedOrder
                spaces[si].tabs = tabs
                spaces[si].pinnedOrder = root
                spaces[si].nestedOrder = nested
            }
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
