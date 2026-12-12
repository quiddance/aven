import AppKit
import AvenCore
import Combine
import CryptoKit
import Foundation

public typealias LiveFolderService = AvenCore.LiveFolderService
public typealias LiveFolderSource = AvenCore.LiveFolderSource
public typealias LiveFolderItem = AvenCore.LiveFolderItem

@MainActor
public final class LiveFolders: ObservableObject {
    public struct Status: Equatable {
        public var refreshing = false
        public var checked: Date?
        public var error: String?
    }
    @Published public private(set) var statuses = [UUID: Status]()
    private weak var store: AvenStore?
    private let credentials: any LiveFolderCredentialStorage
    private let fetch: LiveFolderAPI.Fetch?
    typealias SessionRead = @MainActor (LiveFolderWebsiteQuery, UUID) async throws -> EssentialPageSnapshot
    private let sessionRead: SessionRead?
    private var requests = [UUID: Task<Void, Never>]()
    private var timer: Timer?
    private var refreshPolicy = LiveFolderRefreshPolicy()
    private var changingConnections = Set<UUID>()
    private var discoveries: [String: (id: UUID, profile: UUID, space: UUID, tab: UUID, task: Task<Void, Never>)] = [:]

    init(
        store: AvenStore, credentials: any LiveFolderCredentialStorage = LiveFolderKeys(),
        fetch: LiveFolderAPI.Fetch? = nil,
        sessionRead: SessionRead? = nil
    ) {
        self.store = store
        self.credentials = credentials
        self.fetch = fetch
        self.sessionRead = sessionRead
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDue() }
        }
        refreshDue()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for request in requests.values { request.cancel() }
        requests.removeAll()
        refreshPolicy.cancelAll()
        for discovery in discoveries.values { discovery.task.cancel() }
        discoveries.removeAll()
    }

    func cancelUnavailable() {
        if let store {
            refreshPolicy.retainConnections(
                Set(
                    store.workspace.spaces.flatMap { space in
                        store.profilePreferences(space.profileID).liveFolderSources.map {
                            LiveFolderRefreshPolicy.Connection(profile: space.profileID, id: $0.connectionID)
                        }
                    }))
        }
        for (key, discovery) in discoveries {
            guard let store, !store.isSpaceLocked(discovery.space),
                store.profile(forTab: discovery.tab) == discovery.profile,
                store.liveFolderPreferences(discovery.profile).automaticConnections != false
            else { discoveries.removeValue(forKey: key)?.task.cancel(); continue }
        }
        for id in Set(requests.keys).union(statuses.keys) where context(id) == nil {
            requests.removeValue(forKey: id)?.cancel()
            statuses[id] = nil
            refreshPolicy.cancel(id)
        }
    }

    public func refreshDue() {
        guard let store else { return }
        cancelUnavailable()
        discoverAvailable()
        for space in store.workspace.spaces
        where !store.isSpaceLocked(space.id) && store.liveFolderPreferences(space.profileID).automaticRefresh {
            for folder in space.folders where folder.live != nil { refresh(folder.id) }
        }
    }

    func discoverAvailable() {
        guard let store, !store.isPrivate else { return }
        for space in store.workspace.spaces
        where !store.isSpaceLocked(space.id)
            && store.liveFolderPreferences(space.profileID).automaticConnections != false
            && store.liveFolderPreferences(space.profileID).automaticRefresh
        {
            for tab in space.tabs where tab.liveItem == nil && store.profile(forTab: tab.id) == space.profileID {
                guard let page = store.engineOwner.pages[tab.id], !page.loading, let address = page.committedURL,
                    var source = LiveFolderWebsiteQuery.source(for: address),
                    !space.folders.contains(where: { $0.live?.service == source.service })
                else { continue }
                let existing = store.profilePreferences(space.profileID).liveFolderSources.filter {
                    $0.service == source.service
                }
                if !existing.isEmpty {
                    guard let same = existing.first(where: { $0.sessionURL == source.sessionURL }) else { continue }
                    source = same
                }
                let key = space.profileID.uuidString + ":" + source.service.rawValue
                guard discoveries[key] == nil else { continue }
                let configured = source
                let ticket = UUID()
                discoveries[key] = (
                    ticket, space.profileID, space.id, tab.id,
                    Task { [weak self, weak page] in
                        guard let self, let page else { return }
                        defer { if self.discoveries[key]?.id == ticket { self.discoveries[key] = nil } }
                        guard let snapshot = try? await store.smartPages.snapshot(page), snapshot.signedIn == true,
                            !snapshot.signedOut,
                            snapshot.url == address, snapshot.account?.isEmpty == false, !Task.isCancelled,
                            self.discoveries[key]?.id == ticket,
                            store.liveFolderPreferences(space.profileID).automaticConnections != false,
                            store.liveFolderPreferences(space.profileID).automaticRefresh,
                            !store.isSpaceLocked(space.id), store.profile(forTab: tab.id) == space.profileID,
                            store.engineOwner.pages[tab.id] === page, page.committedURL == address,
                            let current = store.workspace.spaces.first(where: { $0.id == space.id }),
                            current.profileID == space.profileID,
                            !current.folders.contains(where: { $0.live?.service == configured.service })
                        else { return }
                        if let saved = store.profilePreferences(space.profileID).liveFolderSources.first(where: {
                            $0.service == configured.service
                        }) {
                            guard saved.sessionURL == configured.sessionURL else { return }
                            store.showLiveFolder(saved, inSpace: space.id)
                        } else {
                            try? await self.configure(configured, spaceID: space.id, secret: "", user: "")
                        }
                    }
                )
            }
        }
    }

    public func refresh(_ folder: UUID, force: Bool = false) {
        guard let (store, space, source) = context(folder),
            let request = refreshPolicy.begin(
                folder: folder, profile: space.profileID, source: source,
                preferences: store.liveFolderPreferences(space.profileID), checked: statuses[folder]?.checked,
                force: force, now: Date())
        else { return }
        statuses[folder, default: Status()].refreshing = true
        requests[folder] = Task { [weak self] in
            await self?.load(folder, request: request, space: space, source: source)
        }
    }

    private func context(_ folder: UUID) -> (AvenStore, AvenSpace, LiveFolderSource)? {
        guard let store, !store.isPrivate else { return nil }
        for space in store.workspace.spaces where !store.isSpaceLocked(space.id) {
            if let source = space.folders.first(where: { $0.id == folder })?.live,
                source.profileID == space.profileID,
                store.profilePreferences(space.profileID).liveFolderSources.contains(where: {
                    $0.connectionID == source.connectionID && $0.profileID == space.profileID
                        && $0.revision == source.revision
                })
            {
                return (store, space, source)
            }
        }
        return nil
    }

    private func load(
        _ folder: UUID, request: LiveFolderRefreshPolicy.Request, space: AvenSpace, source: LiveFolderSource
    ) async {
        defer {
            if refreshPolicy.finish(request) {
                requests[folder] = nil
                statuses[folder, default: Status()].refreshing = false
            }
        }
        do {
            let key: LiveFolderCredential?
            if source.service == .feeds || source.sessionURL != nil {
                key = nil
            } else if space.protection != nil {
                guard let store, !store.isSpaceLocked(space.id),
                    let data = try SpaceStorageFiles.liveCredential(
                        profile: space.profileID, workspace: store.workspaceURL,
                        connection: source.connectionID, operation: .read)
                else { throw LiveFolderAPIError.credentials }
                key = try JSONDecoder().decode(LiveFolderCredential.self, from: data)
            } else {
                key = try await credentials.read(profile: space.profileID, source: source)
            }
            try Task.checkCancellation()
            guard let (_, current, configuration) = context(folder), current.profileID == space.profileID,
                refreshPolicy.accepts(request, profile: current.profileID, source: configuration)
            else { return }
            var removed = Set<String>()
            var identity: String?
            let items: [LiveFolderItem]
            if source.sessionURL != nil {
                (items, removed, identity) = try await loadWebsite(
                    source, profile: space.profileID,
                    valid: { [weak self] in
                        guard let self, let (_, current, configured) = self.context(folder) else { return false }
                        return self.refreshPolicy.accepts(request, profile: current.profileID, source: configured)
                    })
            } else {
                let load: LiveFolderAPI.Fetch =
                    fetch ?? { [weak store] request in
                        guard let store else { throw CancellationError() }
                        return try await store.fetchNetwork(request, profile: space.profileID)
                    }
                items = try await LiveFolderAPI.load(source, credential: key, fetch: load)
            }
            try Task.checkCancellation()
            guard let (store, current, configuration) = context(folder), current.profileID == space.profileID,
                refreshPolicy.accepts(request, profile: current.profileID, source: configuration)
            else { return }
            let open = Set(store.engineOwner.pages.keys)
            let accountChanged = source.sessionURL != nil && source.sessionIdentity != identity
            let changed = store.applyWorkspace {
                if accountChanged {
                    _ = $0.refreshProfileLiveFolders(
                        profile: space.profileID, connection: source.connectionID, revision: source.revision, items: [],
                        openTabs: open)
                    var updated = source; updated.sessionIdentity = identity
                    _ = $0.configureLiveConnection(updated, profile: space.profileID)
                }
                return $0.refreshProfileLiveFolders(
                    profile: space.profileID, connection: source.connectionID, revision: source.revision, items: items,
                    openTabs: open,
                    retainingMissing: source.sessionURL != nil && !accountChanged
                        && (source.service != .github || source.activityPeriod == .allTime), removing: removed)
                    || accountChanged
            }
            if changed { store.persist() }
            for target in store.workspace.spaces where target.profileID == space.profileID {
                for view in target.folders where view.live?.connectionID == source.connectionID {
                    statuses[view.id] = Status(checked: Date())
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard let (_, current, configured) = context(folder),
                refreshPolicy.accepts(request, profile: current.profileID, source: configured)
            else { return }
            if case LiveFolderAPIError.rateLimited = error {
                refreshPolicy.rateLimited(request, now: Date())
            }
            let identityFailure =
                error as? DynamicEssentials.Failure == .signedOut
                || error as? DynamicEssentials.Failure == .accountChanged
            if identityFailure, let store {
                if store.applyWorkspace({
                    $0.refreshProfileLiveFolders(
                        profile: space.profileID, connection: source.connectionID, revision: source.revision, items: [],
                        openTabs: Set(store.engineOwner.pages.keys))
                }) {
                    store.persist()
                }
            }
            let message =
                identityFailure
                ? "Open \(source.service.rawValue) in this profile and sign in to update the folder."
                : (error as? LiveFolderAPIError)?.localizedDescription
                    ?? "Couldn’t read this website view. Open the service in this profile, or choose an access token in its settings. Existing pins are still available."
            if let store {
                for target in store.workspace.spaces where target.profileID == space.profileID {
                    for view in target.folders where view.live?.connectionID == source.connectionID {
                        statuses[view.id] = Status(checked: Date(), error: message)
                    }
                }
            }
        }
    }

    public func configure(_ source: LiveFolderSource, spaceID: UUID, secret: String, user: String) async throws {
        guard let store, !store.isPrivate, !store.isSpaceLocked(spaceID), source.isValid,
            let space = store.workspace.spaces.first(where: { $0.id == spaceID }),
            source.profileID == nil || source.profileID == space.profileID,
            !changingConnections.contains(source.connectionID),
            !store.workspace.profiles.contains(where: {
                $0.id != space.profileID
                    && $0.preferences?.liveFolderSources.contains(where: { $0.connectionID == source.connectionID })
                        == true
            })
        else { throw LiveFolderAPIError.invalid }
        var source = source
        source.profileID = space.profileID
        changingConnections.insert(source.connectionID)
        defer { changingConnections.remove(source.connectionID) }
        if let saved = store.profilePreferences(space.profileID).liveFolderSources.first(where: {
            $0.connectionID == source.connectionID
        }),
            saved.revision != source.revision
        {
            throw LiveFolderAPIError.invalid
        }
        let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if let saved = store.profilePreferences(space.profileID).liveFolderSources.first(where: {
            $0.connectionID == source.connectionID
        }),
            saved.site != source.site, source.service != .feeds, source.sessionURL == nil, secret.isEmpty
        {
            throw LiveFolderAPIError.credentials
        }
        guard source.sessionURL == nil || secret.isEmpty else { throw LiveFolderAPIError.invalid }
        if source.service != .feeds, source.sessionURL == nil, !secret.isEmpty {
            guard secret.utf8.count <= 8192, !secret.contains("\n"), !secret.contains("\r"),
                !user.contains("\r"), !user.contains("\n"), !user.contains(":"), user.utf8.count <= 512
            else { throw LiveFolderAPIError.credentials }
            let credential = LiveFolderCredential(secret: secret, user: user)
            if space.protection != nil {
                _ = try SpaceStorageFiles.liveCredential(
                    profile: space.profileID, workspace: store.workspaceURL,
                    connection: source.connectionID, operation: .write(try JSONEncoder().encode(credential)))
            } else {
                try await credentials.write(credential, profile: space.profileID, source: source)
            }
        }
        guard !Task.isCancelled, !store.isSpaceLocked(spaceID),
            store.workspace.spaces.first(where: { $0.id == spaceID })?.profileID == space.profileID
        else { throw CancellationError() }
        source.revision = UUID()
        guard let folder = store.applyWorkspace({ $0.configureLiveFolder(source, inSpace: spaceID) }) else {
            throw LiveFolderAPIError.invalid
        }
        cancelConnection(profile: space.profileID, connection: source.connectionID)
        store.persist()
        if !source.paused { refresh(folder, force: true) }
    }

    public func disconnect(_ folder: UUID) async throws {
        guard let (store, space, source) = context(folder) else { return }
        guard !changingConnections.contains(source.connectionID) else { throw LiveFolderAPIError.invalid }
        changingConnections.insert(source.connectionID)
        defer { changingConnections.remove(source.connectionID) }
        cancelConnection(profile: space.profileID, connection: source.connectionID)
        if space.protection != nil {
            _ = try SpaceStorageFiles.liveCredential(
                profile: space.profileID, workspace: store.workspaceURL,
                connection: source.connectionID, operation: .remove)
        } else {
            try await credentials.remove(profile: space.profileID, source: source)
        }
        guard store.isProfileAccessible(space.profileID),
            store.profilePreferences(space.profileID).liveFolderSources.contains(where: {
                $0.connectionID == source.connectionID && $0.revision == source.revision
            })
        else { return }
        var paused = source
        paused.paused = true
        paused.revision = UUID()
        _ = store.applyWorkspace { $0.configureLiveConnection(paused, profile: space.profileID) }
        store.persist()
        statuses[folder] = Status(error: "Disconnected. Your pins remain available.")
    }

    public func restoreDismissed(_ folder: UUID) {
        guard let (store, space, original) = context(folder) else { return }
        var source = original
        source.dismissedItems = []
        source.revision = UUID()
        cancelConnection(profile: space.profileID, connection: source.connectionID)
        _ = store.applyWorkspace { $0.configureLiveFolder(source, inSpace: space.id) }
        store.persist()
        refresh(folder, force: true)
    }

    private func cancelConnection(profile: UUID, connection: UUID) {
        guard let store else { return }
        for space in store.workspace.spaces where space.profileID == profile {
            for folder in space.folders where folder.live?.connectionID == connection {
                requests.removeValue(forKey: folder.id)?.cancel()
                statuses[folder.id] = nil
            }
        }
        refreshPolicy.cancelConnection(profile: profile, connection: connection)
    }

    func loadWebsite(_ source: LiveFolderSource, profile: UUID, valid: @escaping () -> Bool) async throws -> (
        [LiveFolderItem], Set<String>, String?
    ) {
        var queries = LiveFolderWebsiteQuery.queries(for: source)
        guard !queries.isEmpty else { throw LiveFolderAPIError.invalid }
        var items: [LiveFolderItem] = [], removed = Set<String>()
        var identity: String?
        while !queries.isEmpty {
            let query = queries.removeFirst()
            try Task.checkCancellation()
            guard valid(), let store else { throw CancellationError() }
            let snapshot: EssentialPageSnapshot
            if let sessionRead {
                snapshot = try await sessionRead(query, profile)
            } else {
                snapshot = try await store.smartPages.read(
                    url: query.url, profile: profile, accepts: query.acceptsPage,
                    ready: { !query.items(in: $0).isEmpty }, valid: valid)
            }
            guard valid() else { throw CancellationError() }
            guard query.acceptsPage(snapshot.url) else { throw DynamicEssentials.Failure.accountChanged }
            guard !snapshot.signedOut else { throw DynamicEssentials.Failure.signedOut }
            guard snapshot.signedIn == true else { throw DynamicEssentials.Failure.unavailable }
            guard let account = snapshot.account?.trimmingCharacters(in: .whitespacesAndNewlines), !account.isEmpty,
                account.utf8.count <= 512
            else { throw DynamicEssentials.Failure.unavailable }
            let observed = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
            if let identity, identity != observed { throw DynamicEssentials.Failure.accountChanged }
            identity = observed
            items += query.items(in: snapshot)
            removed.formUnion(query.items(in: snapshot, closedOnly: true).map(\.key))
            if let next = query.nextPage(in: snapshot) { queries.insert(next, at: 0) }
        }
        guard items.count <= 5000 else { throw LiveFolderAPIError.tooMany }
        return (items.filter { !removed.contains($0.key) }, removed, identity)
    }

}

extension AvenStore {
    public func suggestedLiveFolderSessionURL(_ service: LiveFolderService, inSpace id: UUID) -> URL? {
        guard let space = workspace.spaces.first(where: { $0.id == id }), !isSpaceLocked(id) else { return nil }
        for candidate in workspace.spaces where candidate.profileID == space.profileID && !isSpaceLocked(candidate.id) {
            for tab in candidate.tabs where profile(forTab: tab.id) == space.profileID {
                if let source = LiveFolderWebsiteQuery.source(for: tab.url), source.service == service {
                    return source.sessionURL
                }
            }
        }
        switch service {
        case .github: return URL(string: "https://github.com")
        case .gitlab: return URL(string: "https://gitlab.com")
        default: return nil
        }
    }
    public func liveFolderPreferences(_ profile: UUID) -> LiveFolderPreferences {
        profilePreferences(profile).liveFolders ?? LiveFolderPreferences()
    }
    public func availableLiveFolders(inSpace id: UUID) -> [LiveFolderSource] {
        guard let space = workspace.spaces.first(where: { $0.id == id }), !isSpaceLocked(id) else { return [] }
        return profilePreferences(space.profileID).liveFolderSources.filter { $0.profileID == space.profileID }
    }
    public func showLiveFolder(_ source: LiveFolderSource, inSpace id: UUID) {
        guard !isPrivate, !isSpaceLocked(id),
            availableLiveFolders(inSpace: id).contains(where: {
                $0.connectionID == source.connectionID && $0.revision == source.revision
            }),
            let folder = applyWorkspace({ $0.configureLiveFolder(source, inSpace: id) })
        else { return }
        persist()
        liveFolders.refresh(folder, force: true)
    }

    public func keepLiveItemAsPin(_ id: UUID) {
        guard tab(id)?.liveItem != nil else { return }
        if applyWorkspace({ $0.keepLiveItemAsPin(id) }) != nil { persist() }
    }
}
