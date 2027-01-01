import Foundation

public enum SearchEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case duckDuckGo = "DuckDuckGo", google = "Google", bing = "Bing", brave = "Brave", ecosia = "Ecosia"
    public var id: String { rawValue }
    public var displayName: String { self == .bing ? "Microsoft Bing" : rawValue }
    public var keyword: String {
        switch self {
        case .duckDuckGo: "duckduckgo.com";
        case .google: "google.com";
        case .bing: "bing.com";
        case .brave: "search.brave.com";
        case .ecosia: "ecosia.org"
        }
    }
    public func url(_ query: String) -> URL {
        var url = URLComponents(
            string: "https://\(keyword)/\(self == .google || self == .bing || self == .brave ? "search" : "")")!
        url.queryItems = [URLQueryItem(name: "q", value: query)]
        return url.url!
    }
}

public struct ProfilePreferences: Codable, Equatable, Sendable {
    public var liveFolders: LiveFolderPreferences?
    public var liveFolderSources: [LiveFolderSource] = []
    public var dynamicEssentials = DynamicEssentialPreferences()
    public var essentialPreviews: [String: EssentialPreviewSettings] = [:]
    public static let extensionPinLimit = 3
    public var searchEngine: SearchEngine = .duckDuckGo
    public var suggestions = true
    public var searchProviders: [SearchProvider] = []
    public var archiveHours = 12
    public var newDocument = "https://docs.new"
    public private(set) var pinnedExtensionIDs: [String] = []
    private var extensionPinsBySpace: [String: [String]]?
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case liveFolders, liveFolderSources, dynamicEssentials, essentialPreviews
        case searchEngine, suggestions, searchProviders, archiveHours, newDocument, pinnedExtensionIDs
        case extensionPinsBySpace
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        liveFolders = (try? values.decode(LiveFolderPreferences.self, forKey: .liveFolders)).flatMap {
            $0.isValid ? $0 : nil
        }
        liveFolderSources = (try? values.decode([LiveFolderSource].self, forKey: .liveFolderSources)) ?? []
        dynamicEssentials =
            (try? values.decode(DynamicEssentialPreferences.self, forKey: .dynamicEssentials)) ?? .init()
        essentialPreviews =
            ((try? values.decode([String: EssentialPreviewSettings].self, forKey: .essentialPreviews)) ?? [:])
            .filter { $0.key.utf8.count <= 16384 && $0.value.isValid }
        searchEngine = (try? values.decode(SearchEngine.self, forKey: .searchEngine)) ?? .duckDuckGo
        suggestions = (try? values.decode(Bool.self, forKey: .suggestions)) ?? true
        searchProviders = (try? values.decode([SearchProvider].self, forKey: .searchProviders)) ?? []
        archiveHours =
            (try? values.decode(Int.self, forKey: .archiveHours)).flatMap {
                [0, 12, 24, 168, 720].contains($0) ? $0 : nil
            } ?? 12
        newDocument =
            (try? values.decode(String.self, forKey: .newDocument)).flatMap {
                URL(string: $0)?.scheme == "https" ? $0 : nil
            } ?? "https://docs.new"
        pinnedExtensionIDs = Self.validPins((try? values.decode([String].self, forKey: .pinnedExtensionIDs)) ?? [])
        if let saved = try? values.decode([String: [String]].self, forKey: .extensionPinsBySpace) {
            extensionPinsBySpace = saved.filter { UUID(uuidString: $0.key) != nil }.mapValues(Self.validPins)
        }
    }

    private static func validPins(_ ids: [String]) -> [String] {
        var pins: [String] = []
        for id in ids where isExtensionID(id) && !pins.contains(id) {
            pins.append(id)
            if pins.count == extensionPinLimit { break }
        }
        return pins
    }

    public static func isExtensionID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (97...112).contains($0) }
    }

    // Keep the legacy list for older clients. A new Space starts empty after migration.
    package mutating func migrateExtensionPins(to spaces: [UUID]) {
        guard extensionPinsBySpace == nil, !pinnedExtensionIDs.isEmpty else { return }
        extensionPinsBySpace = [:]
        for id in spaces { extensionPinsBySpace?[id.uuidString] = pinnedExtensionIDs }
    }

    public func extensionPins(in space: UUID) -> [String] {
        extensionPinsBySpace?[space.uuidString] ?? []
    }

    public mutating func toggleExtensionPin(_ id: String, in space: UUID, availableIDs: Set<String>) {
        guard let pins = Self.togglingExtensionPin(id, in: extensionPins(in: space), availableIDs: availableIDs)
        else { return }
        if extensionPinsBySpace == nil { extensionPinsBySpace = [:] }
        extensionPinsBySpace?[space.uuidString] = pins.isEmpty ? nil : pins
    }

    package static func togglingExtensionPin(_ id: String, in current: [String], availableIDs: Set<String>) -> [String]?
    {
        guard isExtensionID(id), availableIDs.contains(id) else { return nil }
        var pins = current
        if let index = pins.firstIndex(of: id) {
            pins.remove(at: index)
        } else {
            pins.removeAll { !availableIDs.contains($0) }
            guard pins.count < extensionPinLimit else { return nil }
            pins.append(id)
        }
        return pins
    }
}

public enum TrafficMatch: String, Codable, CaseIterable, Sendable {
    case host = "Host", contains = "URL contains", prefix = "URL starts with", equals = "URL equals"
}
public struct TrafficRule: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var match: TrafficMatch = .contains
    public var pattern: String
    public var spaceID: UUID
    public var enabled = true
    public init(pattern: String, spaceID: UUID) { self.pattern = pattern; self.spaceID = spaceID }
    public func matches(_ url: URL) -> Bool {
        guard enabled, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        let pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch match {
        case .host:
            let host = url.host?.lowercased() ?? ""
            return host == pattern || host.hasSuffix("." + pattern)
        case .equals: return url.absoluteString.lowercased() == pattern
        case .contains: return url.absoluteString.lowercased().contains(pattern)
        case .prefix: return url.absoluteString.lowercased().hasPrefix(pattern)
        }
    }
}

public enum QuickViewHoverModifier: String, CaseIterable, Codable, Sendable {
    case shift, option, control, command, off
}

public struct TabSwitcherPreferences: Codable, Equatable, Sendable {
    public enum Count: Int, Codable, CaseIterable, Sendable {
        case three = 3, five = 5, seven = 7
    }

    public enum Layout: String, Codable, Sendable { case list, gallery }
    public enum Scope: String, Codable, Sendable { case currentSpace, allSpaces }

    public var count = Count.five
    public var layout = Layout.list
    public var scope = Scope.allSpaces

    public init() {}

    private enum CodingKeys: CodingKey { case count, layout, scope }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        count = (try? values.decode(Count.self, forKey: .count)) ?? .five
        layout = (try? values.decode(Layout.self, forKey: .layout)) ?? .list
        scope = (try? values.decode(Scope.self, forKey: .scope)) ?? .allSpaces
    }
}

public struct BrowserPreferences: Codable, Equatable, Sendable {
    public var liveFolders = LiveFolderPreferences()
    public var contentBlocking = ContentBlockingPreferences()
    public var grain = 0.0
    public var transparentWebContent = false
    public var automaticSiteStyleUpdates = false
    public var siteTransparencyRules: [SiteTransparencyRule] = []
    public var restoreSession = true
    public var warnBeforeQuitting = true
    public var automaticAppUpdates = true
    public var showFullURL = false
    public var tabSwitcher = TabSwitcherPreferences()
    public var tabDragHaptics = true
    public var glanceGlobalShortcut = false
    public var glanceModifierClick = true
    public var externalLinksInGlance = true
    public static func isValidGlanceArchiveHours(_ hours: Int) -> Bool {
        [0, 1, 6, 12, 24, 168, 720].contains(hours)
    }

    public var glanceArchiveHours = 6
    public var quickViewShiftClick = true
    public var quickViewHoverModifier = QuickViewHoverModifier.shift
    public var shareEssentials = false
    public var quickViewPinnedLinks = true
    public var icon = "ivory" {
        didSet { usesCustomIcon = nil }
    }
    private var usesCustomIcon: Bool?
    package private(set) var savedIcon: AppIconDesign?
    package var customIcon: AppIconDesign? {
        get { usesCustomIcon == true ? savedIcon : nil }
        set {
            if let newValue { savedIcon = newValue }
            usesCustomIcon = newValue == nil ? nil : true
        }
    }
    public var trafficRules: [TrafficRule] = []
    public var defaultLinkSpaceID: UUID?
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case liveFolders
        case contentBlocking
        case quickViewHoverModifier, tabSwitcher, shareEssentials
        case grain, transparentWebContent, automaticSiteStyleUpdates, siteTransparencyRules
        case restoreSession, warnBeforeQuitting, automaticAppUpdates, showFullURL, tabDragHaptics, glanceGlobalShortcut,
            glanceModifierClick,
            externalLinksInGlance, glanceArchiveHours, quickViewShiftClick = "peekShiftClick", quickViewPinnedLinks =
            "peekPinnedLinks", icon, savedIcon, usesCustomIcon, trafficRules, defaultLinkSpaceID
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let liveFolders = try? values.decode(LiveFolderPreferences.self, forKey: .liveFolders)
        if let liveFolders, liveFolders.isValid { self.liveFolders = liveFolders }
        contentBlocking =
            (try? values.decode(ContentBlockingPreferences.self, forKey: .contentBlocking))
            ?? ContentBlockingPreferences()
        grain =
            (try? values.decode(Double.self, forKey: .grain)).flatMap {
                $0.isFinite && (0...1).contains($0) ? $0 : nil
            } ?? 0
        transparentWebContent = (try? values.decode(Bool.self, forKey: .transparentWebContent)) ?? false
        automaticSiteStyleUpdates = (try? values.decode(Bool.self, forKey: .automaticSiteStyleUpdates)) ?? false
        let rules = (try? values.decode([SiteTransparencyRule].self, forKey: .siteTransparencyRules)) ?? []
        var hosts = Set<String>()
        siteTransparencyRules = rules.compactMap { rule in
            guard let normalized = rule.normalized(), hosts.insert(normalized.host).inserted else { return nil }
            return normalized
        }
        restoreSession = (try? values.decode(Bool.self, forKey: .restoreSession)) ?? true
        warnBeforeQuitting = (try? values.decode(Bool.self, forKey: .warnBeforeQuitting)) ?? true
        automaticAppUpdates = (try? values.decode(Bool.self, forKey: .automaticAppUpdates)) ?? true
        showFullURL = (try? values.decode(Bool.self, forKey: .showFullURL)) ?? false
        tabDragHaptics = (try? values.decode(Bool.self, forKey: .tabDragHaptics)) ?? true
        glanceGlobalShortcut = (try? values.decode(Bool.self, forKey: .glanceGlobalShortcut)) ?? false
        glanceModifierClick = (try? values.decode(Bool.self, forKey: .glanceModifierClick)) ?? true
        externalLinksInGlance = (try? values.decode(Bool.self, forKey: .externalLinksInGlance)) ?? true
        glanceArchiveHours =
            (try? values.decode(Int.self, forKey: .glanceArchiveHours)).flatMap {
                Self.isValidGlanceArchiveHours($0) ? $0 : nil
            } ?? 6
        quickViewShiftClick = (try? values.decode(Bool.self, forKey: .quickViewShiftClick)) ?? true
        tabSwitcher = (try? values.decode(TabSwitcherPreferences.self, forKey: .tabSwitcher)) ?? .init()
        quickViewHoverModifier =
            (try? values.decode(QuickViewHoverModifier.self, forKey: .quickViewHoverModifier)) ?? .shift
        shareEssentials = (try? values.decode(Bool.self, forKey: .shareEssentials)) ?? false
        quickViewPinnedLinks = (try? values.decode(Bool.self, forKey: .quickViewPinnedLinks)) ?? true
        icon =
            (try? values.decode(String.self, forKey: .icon)).flatMap {
                AppIconPreset(rawValue: $0)?.rawValue
            } ?? "ivory"
        if let design = try? values.decode(AppIconDesign.self, forKey: .savedIcon), design.isValid {
            savedIcon = design
            usesCustomIcon = try? values.decode(Bool.self, forKey: .usesCustomIcon)
        }
        trafficRules = (try? values.decode([TrafficRule].self, forKey: .trafficRules)) ?? []
        defaultLinkSpaceID = try? values.decode(UUID.self, forKey: .defaultLinkSpaceID)
    }
}

public struct GlanceRecord: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var url: URL
    public var title: String
    public var profileID: UUID
    public var updatedAt = Date()
    public var pendingWebNavigation: Bool?
    public init(url: URL, title: String, profileID: UUID) {
        self.url = url; self.title = title; self.profileID = profileID
    }
}

extension Workspace {
    public func trafficSpace(for url: URL) -> AvenSpace? {
        trafficSpace(for: url, rules: preferences?.trafficRules ?? [])
    }

    func trafficSpace(for url: URL, rules: [TrafficRule]) -> AvenSpace? {
        for rule in rules where rule.matches(url) {
            if let space = spaces.first(where: { $0.id == rule.spaceID }) { return space }
        }
        return nil
    }
}
