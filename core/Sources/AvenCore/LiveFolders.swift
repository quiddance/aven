import Foundation

public enum LiveFolderService: String, Codable, CaseIterable, Identifiable, Sendable {
    case github = "GitHub", gitlab = "GitLab", linear = "Linear", jira = "Jira", feeds = "Feeds"
    public var id: String { rawValue }

    public var iconSymbol: String {
        switch self {
        case .github: "github"
        case .gitlab: "arrow.triangle.branch"
        case .linear: "circle.lefthalf.filled"
        case .jira: "checkmark.circle.fill"
        case .feeds: "rss"
        }
    }
}

public struct LiveFolderPreferences: Codable, Equatable, Sendable {
    public var automaticRefresh = true
    public var refreshMinutes = 5
    public var automaticConnections: Bool?
    public init() {}
    public var isValid: Bool { [1, 5, 15, 30].contains(refreshMinutes) }
}

public enum LiveFolderActivityPeriod: String, Codable, CaseIterable, Identifiable, Sendable {
    case week, month, threeMonths, sixMonths, year, allTime
    public static let defaultPeriod: Self = .month
    public var id: Self { self }
    public var title: String {
        switch self {
        case .week: "Last week"
        case .month: "Last month"
        case .threeMonths: "Last 3 months"
        case .sixMonths: "Last 6 months"
        case .year: "Last year"
        case .allTime: "All time"
        }
    }
    public func cutoff(before now: Date = Date()) -> String? {
        guard self != .allTime else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let months: Int
        switch self {
        case .threeMonths: months = 3
        case .sixMonths: months = 6
        case .year: months = 12
        default: months = 1
        }
        guard
            let date = calendar.date(
                byAdding: self == .week ? .day : .month,
                value: self == .week ? -7 : -months, to: now)
        else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }
}

public struct LiveFolderSource: Codable, Equatable, Sendable {
    public var profileID: UUID?
    public let service: LiveFolderService
    public let connectionID: UUID
    public var revision = UUID()
    public var site: URL?
    /// Absent on existing token connections; a website source uses only its profile's signed-in session.
    public var sessionURL: URL?
    public var sessionIdentity: String?
    public var feeds: [URL] = []
    public var paused = false
    public var includeAssigned = true
    public var includeAuthored = true
    public var includeMentions = true
    public var includeReviews = true
    public var includeIssues = true
    public var includePullRequests = true
    public var activityPeriod: LiveFolderActivityPeriod?
    public var dismissedItems: [String] = []

    public init(service: LiveFolderService, site: URL? = nil) {
        self.service = service
        connectionID = UUID()
        self.site = site
    }

    public var effectiveActivityPeriod: LiveFolderActivityPeriod { activityPeriod ?? .defaultPeriod }

    public func githubActivityQualifier(now: Date = Date()) -> String {
        effectiveActivityPeriod.cutoff(before: now).map { " updated:>=\($0)" } ?? ""
    }

    // Keep older configurations readable so the user can repair an empty filter set.
    package var canRefresh: Bool {
        guard isValid else { return false }
        if sessionURL != nil { return !LiveFolderWebsiteQuery.queries(for: self).isEmpty }
        switch service {
        case .github, .gitlab:
            return includeAssigned || includeAuthored || includeMentions || (includeReviews && includePullRequests)
        case .linear, .jira: return includeAssigned || includeAuthored
        case .feeds: return true
        }
    }

    public var isValid: Bool {
        if let sessionIdentity,
            sessionIdentity.count != 64
                || sessionIdentity.range(of: "^[a-f0-9]{64}$", options: .regularExpression) == nil
        {
            return false
        }
        guard dismissedItems.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2048 })
        else { return false }
        if let site, URLComponents(url: site, resolvingAgainstBaseURL: false)?.query != nil { return false }
        if service == .github || service == .gitlab, !includeIssues && !includePullRequests { return false }
        if let sessionURL {
            guard service != .feeds, feeds.isEmpty, EssentialService.safe(sessionURL) else { return false }
            switch service {
            case .github: return EssentialService.detect(sessionURL) == .github && site == nil
            case .gitlab:
                return site.map { Self.acceptsURL($0, secure: true) && $0.host == sessionURL.host }
                    ?? (EssentialService.detect(sessionURL) == .gitlab)
            case .linear: return EssentialService.detect(sessionURL) == .linear && site == nil
            case .jira: return site?.host == sessionURL.host && site.map { Self.acceptsURL($0, secure: true) } == true
            case .feeds: return false
            }
        }
        switch service {
        case .github, .linear: return site == nil && feeds.isEmpty
        case .gitlab: return feeds.isEmpty && (site.map { Self.acceptsURL($0, secure: true) } ?? true)
        case .jira: return feeds.isEmpty && site.map { Self.acceptsURL($0, secure: true) } == true
        case .feeds:
            return site == nil && !feeds.isEmpty && feeds.count <= 30 && feeds.allSatisfy { Self.acceptsURL($0) }
        }
    }

    public var iconURL: URL? {
        switch service {
        case .github, .feeds: nil
        case .gitlab: site ?? sessionURL ?? URL(string: "https://gitlab.com/")
        case .linear: URL(string: "https://linear.app/")
        case .jira: site ?? sessionURL
        }
    }

    public static func acceptsURL(_ url: URL, secure: Bool = false) -> Bool {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        return (secure ? ["https"] : ["https", "http"]).contains(url.scheme?.lowercased() ?? "")
            && url.host?.isEmpty == false && parts?.user == nil && parts?.password == nil
            && parts?.fragment == nil && url.absoluteString.utf8.count <= 8192
    }
}

public struct LiveFolderItem: Codable, Equatable, Sendable {
    public let key: String
    public let url: URL
    public let title: String
    public var reasons: [String]

    public init(key: String, url: URL, title: String, reasons: [String] = []) {
        self.key = key
        self.url = url
        self.title = title
        self.reasons = reasons
    }

    public var isValid: Bool {
        !key.isEmpty && key.utf8.count <= 2048 && !title.isEmpty && title.utf8.count <= 4096
            && reasons.count <= 12 && reasons.allSatisfy { $0.utf8.count <= 128 }
            && LiveFolderSource.acceptsURL(url)
    }
}

extension AvenSpace {
    package var liveFolderTabIDs: Set<UUID> {
        let managed = Set(folders.filter { $0.live != nil }.map(\.id))
        return Set(tabs.compactMap { $0.folderID.map(managed.contains) == true ? $0.id : nil })
    }
}

extension Workspace {
    /// The browser client supplies currently mounted pages, including other windows.
    @discardableResult
    package mutating func refreshLiveFolder(
        _ folderID: UUID, inSpace spaceID: UUID, revision: UUID, items: [LiveFolderItem], openTabs: Set<UUID>
    ) -> Bool {
        guard items.count <= 5000, items.allSatisfy(\.isValid), let si = spaceIndex(spaceID),
            let fi = spaces[si].folders.firstIndex(where: { $0.id == folderID }),
            let source = spaces[si].folders[fi].live, source.revision == revision,
            source.profileID == spaces[si].profileID
        else { return false }
        var incoming = [LiveFolderItem]()
        var indices = [URL: Int]()
        var keys = Set<String>()
        for item in items {
            if let index = indices[item.url] {
                incoming[index].reasons = Array(Set(incoming[index].reasons + item.reasons)).sorted()
            } else if keys.insert(item.key).inserted {
                indices[item.url] = incoming.count
                incoming.append(item)
            }
        }
        let dismissed = Set(source.dismissedItems)
        var pending = Dictionary(
            uniqueKeysWithValues: incoming.filter { !dismissed.contains($0.key) }.map { ($0.key, $0) })
        var tabs = [AvenTab]()
        let before = spaces[si]
        for var tab in spaces[si].tabs {
            guard tab.folderID == folderID, let previous = tab.liveItem else { tabs.append(tab); continue }
            if let item = pending.removeValue(forKey: previous.key) {
                if tab.url == tab.pinnedURL, !openTabs.contains(tab.id) { tab.url = item.url; tab.title = item.title }
                tab.pinnedURL = item.url
                tab.pinnedTitle = item.title
                tab.liveItem = item
                tabs.append(tab)
            } else if openTabs.contains(tab.id) || tab.id == spaces[si].selectedTabID
                || spaces[si].split(containing: tab.id) != nil || tab.isAwayFromPinnedURL
            {
                tab.liveItem = nil
                tab.folderID = nil
                tab.pinned = false
                tab.pinnedURL = nil
                tab.pinnedTitle = nil
                tabs.append(tab)
            } else {
                tabNavigation?.removeValue(forKey: tab.id)
            }
        }
        for item in incoming where pending[item.key] != nil {
            var tab = AvenTab(url: item.url, title: item.title, pinned: true)
            tab.folderID = folderID
            tab.liveItem = item
            tabs.append(tab)
        }
        spaces[si].tabs = tabs
        return spaces[si] != before
    }

    package mutating func configureLiveConnection(_ source: LiveFolderSource, profile profileID: UUID) -> Bool {
        guard source.isValid, source.profileID == nil || source.profileID == profileID,
            let pi = profiles.firstIndex(where: { $0.id == profileID })
        else { return false }
        var source = source
        source.profileID = profiles[pi].id
        var preferences = profiles[pi].preferences ?? ProfilePreferences()
        if preferences.liveFolders == nil {
            preferences.liveFolders = self.preferences?.liveFolders ?? LiveFolderPreferences()
        }
        var connection = source
        connection.dismissedItems = []
        if let index = preferences.liveFolderSources.firstIndex(where: { $0.connectionID == source.connectionID }) {
            guard preferences.liveFolderSources[index].service == source.service else { return false }
            preferences.liveFolderSources[index] = connection
        } else {
            guard
                !profiles.contains(where: {
                    $0.id != profiles[pi].id
                        && $0.preferences?.liveFolderSources.contains(where: { $0.connectionID == source.connectionID })
                            == true
                })
            else { return false }
            preferences.liveFolderSources.append(connection)
        }
        profiles[pi].preferences = preferences
        for other in spaces.indices where spaces[other].profileID == source.profileID {
            for fi in spaces[other].folders.indices
            where spaces[other].folders[fi].live?.connectionID == source.connectionID {
                let previous = spaces[other].folders[fi].live
                if previous?.site != source.site || previous?.sessionURL != source.sessionURL {
                    for ti in spaces[other].tabs.indices
                    where spaces[other].tabs[ti].folderID == spaces[other].folders[fi].id
                        && spaces[other].tabs[ti].liveItem != nil
                    {
                        spaces[other].tabs[ti].folderID = nil
                        spaces[other].tabs[ti].liveItem = nil
                    }
                }
                var projection = source
                projection.dismissedItems = spaces[other].folders[fi].live?.dismissedItems ?? []
                spaces[other].folders[fi].live = projection
            }
        }
        return true
    }

    package mutating func configureLiveFolder(_ source: LiveFolderSource, inSpace spaceID: UUID) -> UUID? {
        guard let si = spaceIndex(spaceID), configureLiveConnection(source, profile: spaces[si].profileID) else {
            return nil
        }
        var source = source
        source.profileID = spaces[si].profileID
        if let fi = spaces[si].folders.firstIndex(where: { $0.live?.service == source.service }) {
            spaces[si].folders[fi].live = source
            return spaces[si].folders[fi].id
        }
        var folder = AvenFolder(name: source.service.rawValue)
        folder.live = source
        spaces[si].folders.append(folder)
        return folder.id
    }

    package mutating func refreshProfileLiveFolders(
        profile: UUID, connection: UUID, revision: UUID, items: [LiveFolderItem], openTabs: Set<UUID>,
        retainingMissing: Bool = false, removing: Set<String> = []
    ) -> Bool {
        var changed = false
        for space in spaces where space.profileID == profile {
            for folder in space.folders
            where folder.live?.profileID == profile && folder.live?.connectionID == connection {
                let received = Set(items.map(\.key))
                let retained =
                    retainingMissing
                    ? space.tabs.compactMap { tab -> LiveFolderItem? in
                        guard tab.folderID == folder.id, let item = tab.liveItem, !received.contains(item.key),
                            !removing.contains(item.key)
                        else { return nil }
                        return item
                    } : []
                changed =
                    refreshLiveFolder(
                        folder.id, inSpace: space.id, revision: revision, items: items + retained, openTabs: openTabs)
                    || changed
            }
        }
        return changed
    }

    package mutating func migrateSmartFeatures() {
        for si in spaces.indices {
            guard let pi = profiles.firstIndex(where: { $0.id == spaces[si].profileID }) else { continue }
            if spaces[si].dynamicEssentials == nil,
                spaces[si].protection?.storageVersion == nil || unsealedSpaces.contains(spaces[si].id)
            {
                let legacy = profiles[pi].preferences ?? ProfilePreferences()
                spaces[si].dynamicEssentials = legacy.dynamicEssentials
                for ti in spaces[si].tabs.indices {
                    let tab = spaces[si].tabs[ti]
                    if let settings = legacy.essentialPreviews[EssentialSource.preferenceKey(for: tab)] {
                        spaces[si].tabs[ti].essentialPreview = settings
                    }
                }
            }
            for fi in spaces[si].folders.indices {
                guard var source = spaces[si].folders[fi].live else { continue }
                if source.profileID == nil { source.profileID = spaces[si].profileID }
                guard source.profileID == spaces[si].profileID else { continue }
                spaces[si].folders[fi].live = source
                for ti in spaces[si].tabs.indices
                where spaces[si].tabs[ti].folderID == spaces[si].folders[fi].id && spaces[si].tabs[ti].liveItem != nil {
                    if let binding = spaces[si].tabs[ti].profileID, binding != spaces[si].profileID {
                        spaces[si].tabs[ti].profileID = nil
                        spaces[si].tabs[ti].title =
                            spaces[si].tabs[ti].pinnedTitle ?? spaces[si].tabs[ti].liveItem?.title ?? ""
                        spaces[si].tabs[ti].faviconData = nil
                    }
                }
                var preferences = profiles[pi].preferences ?? ProfilePreferences()
                if preferences.liveFolders == nil {
                    preferences.liveFolders = self.preferences?.liveFolders ?? LiveFolderPreferences()
                }
                if !preferences.liveFolderSources.contains(where: { $0.connectionID == source.connectionID }) {
                    source.dismissedItems = []
                    preferences.liveFolderSources.append(source)
                }
                profiles[pi].preferences = preferences
            }
        }
    }

    package mutating func detachSmartFolders(inSpace index: Int) {
        let removed = spaces[index].liveFolderTabIDs
        spaces[index].folders.removeAll { $0.live != nil }
        spaces[index].tabs.removeAll { removed.contains($0.id) }
        spaces[index].splits.removeAll { !$0.tabIDs.allSatisfy { !removed.contains($0) } }
        if let selected = spaces[index].selectedTabID, removed.contains(selected) {
            spaces[index].selectedTabID = spaces[index].tabs.first?.id
        }
        for id in removed {
            tabNavigation?.removeValue(forKey: id)
            webKitNavigation?.removeValue(forKey: id)
        }
    }

    package mutating func keepLiveItemAsPin(_ id: UUID) -> UUID? {
        guard let position = tabLocation(id), let item = spaces[position.space].tabs[position.tab].liveItem else {
            return nil
        }
        var tab = AvenTab(url: item.url, title: item.title, pinned: true)
        tab.icon = spaces[position.space].tabs[position.tab].icon
        spaces[position.space].tabs.append(tab)
        return tab.id
    }

    package func acceptsLiveFolderMove(tab id: UUID, toSpace destination: UUID, placement: TabPlacement?) -> Bool {
        guard let source = tabLocation(id), let target = spaceIndex(destination) else { return false }
        let tab = spaces[source.space].tabs[source.tab]
        if tab.liveItem != nil {
            guard source.space == target, let folder = tab.folderID else { return false }
            return placement == nil || placement == .folder(folder)
        }
        if case .folder(let folder) = placement {
            return spaces[target].folders.first { $0.id == folder }?.live == nil
        }
        return true
    }

    package mutating func dismissLiveItem(_ id: UUID) {
        guard let position = tabLocation(id), let item = spaces[position.space].tabs[position.tab].liveItem,
            let folderID = spaces[position.space].tabs[position.tab].folderID,
            let fi = spaces[position.space].folders.firstIndex(where: { $0.id == folderID }),
            var source = spaces[position.space].folders[fi].live
        else { return }
        if !source.dismissedItems.contains(item.key) {
            source.dismissedItems.append(item.key)
            spaces[position.space].folders[fi].live = source
        }
    }
}
