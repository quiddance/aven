import Foundation

// These snapshots are session-only. Persist settings on the Space and tab, never this state.
package enum SmartPageFailure: Error {
    case unavailable, signedOut, accountChanged

    package var invalidatesAccount: Bool { self == .signedOut || self == .accountChanged }
}

extension DynamicEssentialPreferences {
    package func source(for tab: AvenTab, playerMatchesProfile: Bool) -> EssentialSource? {
        guard enabled, let source = EssentialSource(tab: tab), source.settings.enabled,
            !disabledServices.contains(source.service), !source.service.music || playerMatchesProfile
        else { return nil }
        return source
    }
}

public struct EssentialPreviewState: Equatable, Sendable {
    public var items: [EssentialPreviewItem] = []
    public var checked: Date?
    package var attempted: Date?
    public var stale = false
    public var refreshing = false
    public var message: String?
    public var mediaTitle: String?
    public var mediaArtist: String?
    public init() {}

    package func due(_ preferences: DynamicEssentialPreferences, now: Date) -> Bool {
        guard let attempted else { return true }
        return preferences.automaticRefresh
            && now.timeIntervalSince(attempted) >= Double(preferences.refreshMinutes * 60)
    }

    package init(snapshot: EssentialPageSnapshot, source: EssentialSource, now: Date) throws {
        guard source.acceptsPage(snapshot.url) else { throw SmartPageFailure.accountChanged }
        guard !snapshot.signedOut else { throw SmartPageFailure.signedOut }
        items = snapshot.preview(for: source, now: now)
        checked = now
        attempted = now
        mediaTitle = source.service.music ? snapshot.mediaTitle : nil
        mediaArtist = source.service.music ? snapshot.mediaArtist : nil
        if items.isEmpty && mediaTitle?.isEmpty != false {
            message = "No items available from this page. Open \(source.service.name) to check your account or view."
        }
    }

    package mutating func fail(_ error: Error, source: EssentialSource, now: Date) {
        refreshing = false
        stale = !items.isEmpty || mediaTitle?.isEmpty == false
        switch error {
        case SmartPageFailure.signedOut:
            self = Self()
            message = "Sign in to \(source.service.name) to see your preview."
        case SmartPageFailure.accountChanged:
            self = Self()
            message = "Open \(source.service.name) and confirm this Essential’s account."
        default:
            message =
                stale
                ? "Couldn’t update. Showing the saved preview. Open the service or try Refresh."
                : "Couldn’t update this preview. Open the service or try Refresh."
        }
        attempted = now
    }
}

// A discovery read belongs to a particular tab and the connection, if any, present when it began.
package struct LiveFolderDiscovery: Sendable {
    package let space: UUID
    package let profile: UUID
    package let source: LiveFolderSource
    package let existing: Bool
    package let tab: UUID
    private let url: URL

    package init?(in workspace: Workspace, space: AvenSpace, tab: UUID, url: URL) {
        guard let detected = LiveFolderWebsiteQuery.source(for: url),
            let owner = workspace.profiles.first(where: { $0.id == space.profileID })
        else { return nil }
        let connections = owner.preferences?.liveFolderSources.filter { $0.service == detected.service } ?? []
        let match = connections.first { $0.sessionURL == detected.sessionURL }
        guard connections.isEmpty || match != nil else { return nil }
        self.space = space.id
        profile = owner.id
        source = match ?? detected
        existing = match != nil
        self.tab = tab
        self.url = url
        guard isCurrent(in: workspace) else { return nil }
    }

    package func isCurrent(in workspace: Workspace) -> Bool {
        guard let current = workspace.spaces.first(where: { $0.id == space && $0.profileID == profile }),
            let page = current.tabs.first(where: { $0.id == tab }), page.liveItem == nil, page.url == url,
            (page.profileID ?? profile) == profile,
            !current.folders.contains(where: { $0.live?.service == source.service }),
            let owner = workspace.profiles.first(where: { $0.id == profile })
        else { return false }
        let preferences = owner.preferences?.liveFolders ?? .init()
        guard preferences.automaticConnections != false, preferences.automaticRefresh else { return false }
        let connections = owner.preferences?.liveFolderSources ?? []
        if existing {
            return source.profileID == profile && !source.paused && source.canRefresh && connections.contains(source)
        }
        return !connections.contains(where: { $0.service == source.service })
    }

    package func accepts(_ snapshot: EssentialPageSnapshot, digest: (String) -> String) -> Bool {
        guard snapshot.url == url, let account = try? LiveWebsiteRead.identity(of: snapshot, digest: digest)
        else { return false }
        return source.sessionIdentity == nil || source.sessionIdentity == account
    }
}

// A browser supplies page observations, cancellation and its native SHA-256 provider.
// Keep only the digest for account continuity across paginated queries.
package struct LiveWebsiteRead: Sendable {
    private var queries: [LiveFolderWebsiteQuery]
    private var items: [LiveFolderItem] = []
    private var removed = Set<String>()
    private var identity: String?

    package init(_ source: LiveFolderSource) throws {
        queries = LiveFolderWebsiteQuery.queries(for: source)
        guard !queries.isEmpty else { throw LiveFolderAPIError.invalid }
    }

    package var next: LiveFolderWebsiteQuery? { queries.first }

    fileprivate static func identity(of snapshot: EssentialPageSnapshot, digest: (String) -> String) throws -> String {
        guard !snapshot.signedOut else { throw SmartPageFailure.signedOut }
        guard snapshot.signedIn == true,
            let account = snapshot.account?.trimmingCharacters(in: .whitespacesAndNewlines),
            !account.isEmpty, account.utf8.count <= 512
        else { throw SmartPageFailure.unavailable }
        let observed = digest(account)
        guard observed.utf8.count == 64, observed.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            throw SmartPageFailure.unavailable
        }
        return observed
    }

    package mutating func accept(_ snapshot: EssentialPageSnapshot, digest: (String) -> String) throws {
        guard let query = next, query.acceptsPage(snapshot.url) else { throw SmartPageFailure.accountChanged }
        let observed = try Self.identity(of: snapshot, digest: digest)
        if let identity, identity != observed { throw SmartPageFailure.accountChanged }
        identity = observed
        items += query.items(in: snapshot)
        guard items.count <= 5000 else { throw LiveFolderAPIError.tooMany }
        removed.formUnion(query.items(in: snapshot, closedOnly: true).map(\.key))
        queries.removeFirst()
        if let page = query.nextPage(in: snapshot) { queries.insert(page, at: 0) }
    }

    // An incomplete refresh may already have proved the cached account changed.
    // Never treat a canceled read or a missing identity as evidence by itself.
    package func failure(_ error: Error, for source: LiveFolderSource) -> Error {
        guard !(error is CancellationError), let previous = source.sessionIdentity, let identity,
            previous != identity
        else { return error }
        return SmartPageFailure.accountChanged
    }

    package func result() throws -> ([LiveFolderItem], Set<String>, String?) {
        guard queries.isEmpty else { throw SmartPageFailure.unavailable }
        return (items.filter { !removed.contains($0.key) }, removed, identity)
    }
}

extension Workspace {
    package func ownsLiveConnection(_ source: LiveFolderSource, profile: UUID) -> Bool {
        guard source.profileID == profile else { return false }
        var connection = source
        connection.dismissedItems = []
        return profiles.first(where: { $0.id == profile })?.preferences?.liveFolderSources.contains(connection) == true
    }

    package mutating func clearLiveAccount(_ source: LiveFolderSource, profile: UUID, open: Set<UUID>) -> Bool {
        guard source.sessionURL != nil, ownsLiveConnection(source, profile: profile) else { return false }
        let changed = refreshProfileLiveFolders(
            profile: profile, connection: source.connectionID, revision: source.revision, items: [], openTabs: open)
        guard source.sessionIdentity != nil else { return changed }
        var updated = source
        updated.sessionIdentity = nil
        return configureLiveConnection(updated, profile: profile) || changed
    }

    package mutating func publishLiveItems(
        _ items: [LiveFolderItem], removed: Set<String>, identity: String?, source: LiveFolderSource, profile: UUID,
        open: Set<UUID>
    ) -> Bool {
        guard ownsLiveConnection(source, profile: profile) else { return false }
        let accountChanged = source.sessionURL != nil && source.sessionIdentity != identity
        if accountChanged {
            _ = refreshProfileLiveFolders(
                profile: profile, connection: source.connectionID, revision: source.revision, items: [], openTabs: open)
            var updated = source
            updated.sessionIdentity = identity
            _ = configureLiveConnection(updated, profile: profile)
        }
        return refreshProfileLiveFolders(
            profile: profile, connection: source.connectionID, revision: source.revision, items: items,
            openTabs: open,
            retainingMissing: source.sessionURL != nil && !accountChanged
                && (source.service != .github || source.effectiveActivityPeriod == .allTime), removing: removed)
            || accountChanged
    }
}

extension EssentialSource {
    package func workFeed(connections: [LiveFolderSource]) -> LiveFolderSource? {
        guard var source = githubWorkSource else { return nil }
        if let saved = connections.first(where: { $0.service == .github && $0.sessionURL == source.sessionURL }) {
            source.activityPeriod = saved.activityPeriod
        }
        return source
    }

    package func workSnapshot(_ items: [LiveFolderItem]) -> EssentialPageSnapshot {
        EssentialPageSnapshot(
            url: url, title: service.name, signedOut: false, signedIn: true,
            items: items.map { .init(url: $0.url, title: $0.title, detail: $0.reasons.joined(separator: ", ")) },
            mediaTitle: nil, mediaArtist: nil)
    }
}
