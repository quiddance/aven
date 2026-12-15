import AppKit
import AvenBridge
import AvenCore
import Combine

@MainActor
public final class DynamicEssentials: ObservableObject {
    public struct Preview: Equatable {
        public var items: [EssentialPreviewItem] = []
        public var checked: Date?
        var attempted: Date?
        public var stale = false
        public var refreshing = false
        public var message: String?
        public var mediaTitle: String?
        public var mediaArtist: String?
        public init() {}
    }
    enum Failure: Error { case unavailable, signedOut, accountChanged }
    typealias Read = @MainActor (EssentialSource, UUID, UUID) async throws -> EssentialPageSnapshot
    @Published public private(set) var previews: [UUID: Preview] = [:]
    private weak var store: AvenStore?
    private let readOverride: Read?
    private let now: () -> Date
    private var timer: Timer?
    private var requests: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    private var sources: [UUID: (source: EssentialSource, profile: UUID)] = [:]

    init(store: AvenStore, now: @escaping () -> Date = Date.init, read: Read? = nil) {
        self.store = store; self.now = now; readOverride = read
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.timer != nil else { return }
                self.refreshDue()
            }
        }
        refreshDue()
    }

    func refreshDue() {
        reconcile()
        guard let store else { return }
        for space in store.workspace.spaces
        where store.dynamicEssentialPreferences(inSpace: space.id).automaticRefresh {
            for tab in space.tabs where tab.isEssential {
                guard requests.count < 2 else { return }
                guard let source = source(for: tab.id) else { continue }
                if source.service.music && store.pages[tab.id] == nil { continue }
                refresh(tab.id)
            }
        }
    }

    public func source(for tabID: UUID) -> EssentialSource? {
        guard let store, !store.isPrivate,
            var tab = store.tab(tabID),
            let space = store.space(containingTab: tabID), !store.isSpaceLocked(space.id),
            let profile = store.dynamicEssentialProfile(for: tabID)
        else { return nil }
        let preferences = store.dynamicEssentialPreferences(inSpace: space.id)
        tab.essentialPreview = store.essentialPreviewSettings(for: tabID)
        guard preferences.enabled, let source = EssentialSource(tab: tab), source.settings.enabled,
            !preferences.disabledServices.contains(source.service),
            !source.service.music || store.profile(forTab: tabID) == profile
        else { return nil }
        return source
    }

    public func reconcile() {
        for id in Array(sources.keys) {
            guard let saved = sources[id] else { continue }
            if source(for: id) != saved.source || store?.dynamicEssentialProfile(for: id) != saved.profile {
                discard(id)
            }
        }
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        for id in Array(sources.keys) { discard(id) }
    }

    func owns(_ item: EssentialPreviewItem, from tabID: UUID) -> Bool {
        guard let bound = sources[tabID], store?.dynamicEssentialProfile(for: tabID) == bound.profile,
            source(for: tabID) == bound.source
        else { return false }
        return previews[tabID]?.items.contains(item) == true
    }

    private func discard(_ id: UUID) {
        if let request = requests.removeValue(forKey: id) {
            request.task.cancel()
            for peer in sources.keys
            where peer != id && sources[peer]?.source == sources[id]?.source
                && sources[peer]?.profile == sources[id]?.profile && requests[peer] == nil
            {
                previews[peer]?.refreshing = false
                previews[peer]?.attempted = previews[peer]?.checked
            }
        }
        sources[id] = nil
        previews[id] = nil
    }

    public func refresh(_ tabID: UUID, force: Bool = false) {
        reconcile()
        guard let store, let source = source(for: tabID), let profile = store.dynamicEssentialProfile(for: tabID),
            let space = store.space(containingTab: tabID), requests[tabID] == nil
        else { return }
        let preferences = store.dynamicEssentialPreferences(inSpace: space.id)
        sources[tabID] = (source, profile)
        if !force,
            let pending = sources.first(where: {
                $0.key != tabID && $0.value.profile == profile && $0.value.source == source && requests[$0.key] != nil
            })
        {
            previews[tabID] = previews[pending.key]
            return
        }
        if previews[tabID] == nil,
            let cached = sources.first(where: {
                $0.key != tabID && $0.value.profile == profile && $0.value.source == source
                    && previews[$0.key]?.attempted != nil
            })
        {
            previews[tabID] = previews[cached.key]
        }
        if !force, let attempted = previews[tabID]?.attempted,
            !preferences.automaticRefresh
                || now().timeIntervalSince(attempted) < Double(preferences.refreshMinutes * 60)
        {
            return
        }
        previews[tabID, default: Preview()].refreshing = true
        previews[tabID]?.attempted = now()
        let request = UUID()
        requests[tabID] = (
            request,
            Task { [weak self] in
                guard let self else { return }
                defer {
                    if self.requests[tabID]?.id == request {
                        self.requests[tabID] = nil
                        if self.timer != nil { self.refreshDue() }
                    }
                }
                do {
                    let snapshot: EssentialPageSnapshot
                    if let read = self.readOverride {
                        snapshot = try await read(source, tabID, profile)
                    } else {
                        snapshot = try await self.read(source, tabID: tabID, profile: profile, request: request)
                    }
                    try Task.checkCancellation()
                    guard self.requests[tabID]?.id == request, self.source(for: tabID) == source,
                        self.store?.dynamicEssentialProfile(for: tabID) == profile
                    else { return }
                    guard source.acceptsPage(snapshot.url) else { throw Failure.accountChanged }
                    guard !snapshot.signedOut else { throw Failure.signedOut }
                    var preview = Preview()
                    preview.items = snapshot.preview(for: source)
                    preview.checked = self.now()
                    preview.attempted = preview.checked
                    preview.mediaTitle = source.service.music ? snapshot.mediaTitle : nil
                    preview.mediaArtist = source.service.music ? snapshot.mediaArtist : nil
                    if preview.items.isEmpty && preview.mediaTitle?.isEmpty != false {
                        preview.message =
                            "No items available from this page. Open \(source.service.name) to check your account or view."
                    }
                    self.publish(preview, from: tabID, source: source, profile: profile)
                } catch is CancellationError {
                    return
                } catch {
                    guard self.requests[tabID]?.id == request, self.source(for: tabID) == source,
                        self.store?.dynamicEssentialProfile(for: tabID) == profile
                    else { return }
                    var preview = self.previews[tabID] ?? Preview()
                    preview.refreshing = false
                    preview.stale = !preview.items.isEmpty || preview.mediaTitle?.isEmpty == false
                    switch error {
                    case Failure.signedOut:
                        preview = Preview(); preview.message = "Sign in to \(source.service.name) to see your preview."
                    case Failure.accountChanged:
                        preview = Preview();
                        preview.message = "Open \(source.service.name) and confirm this Essential’s account."
                    default:
                        preview.message =
                            preview.stale
                            ? "Couldn’t update. Showing the saved preview. Open the service or try Refresh."
                            : "Couldn’t update this preview. Open the service or try Refresh."
                    }
                    preview.attempted = self.now()
                    self.publish(preview, from: tabID, source: source, profile: profile)
                }
            }
        )
    }

    private func publish(_ preview: Preview, from tabID: UUID, source: EssentialSource, profile: UUID) {
        for id in Array(sources.keys) where sources[id]?.profile == profile && sources[id]?.source == source {
            guard self.source(for: id) == source, store?.dynamicEssentialProfile(for: id) == profile else { continue }
            if id != tabID { requests.removeValue(forKey: id)?.task.cancel() }
            previews[id] = preview
        }
    }

    private func read(_ source: EssentialSource, tabID: UUID, profile: UUID, request: UUID) async throws
        -> EssentialPageSnapshot
    {
        guard let store else { throw Failure.unavailable }
        // Music reads the actual player; loading a second copy could interrupt playback.
        if source.service.music {
            guard store.profile(forTab: tabID) == profile, let page = store.pages[tabID],
                let url = page.committedURL, source.acceptsPage(url)
            else {
                throw Failure.unavailable
            }
            return try await store.smartPages.snapshot(page)
        }
        let valid = { [weak self] in
            guard let self else { return false }
            return self.requests[tabID]?.id == request && self.source(for: tabID) == source
                && self.store?.dynamicEssentialProfile(for: tabID) == profile
        }
        if var connection = source.githubWorkSource {
            if let saved = store.profilePreferences(profile).liveFolderSources.first(where: {
                $0.service == .github && $0.sessionURL == connection.sessionURL
            }) {
                connection.activityPeriod = saved.activityPeriod
            }
            let (items, _, _) = try await store.liveFolders.loadWebsite(connection, profile: profile, valid: valid)
            return EssentialPageSnapshot(
                url: source.url, title: source.service.name, signedOut: false, signedIn: true,
                items: items.map { .init(url: $0.url, title: $0.title, detail: $0.reasons.joined(separator: ", ")) },
                mediaTitle: nil, mediaArtist: nil)
        }
        return try await store.smartPages.read(
            url: source.requestURL, profile: profile, accepts: source.acceptsPage,
            ready: { !$0.preview(for: source).isEmpty }, valid: valid)
    }

}

extension AvenStore {
    public func dynamicEssentialPreferences(inSpace id: UUID) -> DynamicEssentialPreferences {
        guard !isSpaceLocked(id) else { return .init() }
        return workspace.spaces.first { $0.id == id }?.dynamicEssentials ?? .init()
    }

    public func updateDynamicEssentialPreferences(
        inSpace id: UUID, _ change: (inout DynamicEssentialPreferences) -> Void
    ) {
        guard !isPrivate, !isSpaceLocked(id) else { return }
        var updated = workspace
        guard updated.updateDynamicEssentialPreferences(inSpace: id, change) else { return }
        workspace = updated
        persist()
        dynamicEssentials.refreshDue()
    }

    public func dynamicEssentialProfile(for id: UUID) -> UUID? {
        guard !isPrivate, tab(id)?.isEssential == true,
            let owner = space(containingTab: id), !isSpaceLocked(owner.id), isProfileAccessible(owner.profileID)
        else { return nil }
        return owner.profileID
    }

    public func essentialPreviewSettings(for id: UUID) -> EssentialPreviewSettings {
        guard dynamicEssentialProfile(for: id) != nil else { return .init() }
        return tab(id)?.essentialPreview ?? .init()
    }

    public func updateEssentialPreview(_ id: UUID, settings: EssentialPreviewSettings) {
        guard settings.isValid, dynamicEssentialProfile(for: id) != nil,
            let location = workspace.tabLocation(id)
        else { return }
        workspace.spaces[location.space].tabs[location.tab].essentialPreview = settings
        persist()
    }

    public func openEssentialItem(_ item: EssentialPreviewItem, from id: UUID) {
        guard dynamicEssentials.owns(item, from: id), let source = dynamicEssentials.source(for: id),
            source.acceptsItem(item.url),
            let owner = space(containingTab: id), let profile = dynamicEssentialProfile(for: id),
            !isSpaceLocked(owner.id)
        else { return }
        let url = source.navigationURL(for: item.url)
        let candidates =
            [id]
            + owner.tabs.filter {
                $0.id != id && !$0.pinned
                    && ($0.url == url || source.service == .gmail || $0.url == source.url
                        || $0.url == source.requestURL)
            }.map(\.id)
        for target in candidates {
            guard self.profile(forTab: target) == profile, let page = pages[target],
                !page.accessLocked, !page.loading, page.failure == nil,
                let current = page.committedURL, let route = source.inPageURL(for: item.url, on: current),
                current == route || source.service == .gmail || !page.requiresCloseConfirmation,
                page.responds(to: #selector(AVPage.openEssentialItem(_:on:completion:)))
            else { continue }
            selectTab(target)
            librarySection = nil
            focusBrowser()
            guard current != route, selectedPage === page, page.committedURL == current else { return }
            page.openEssentialItem?(route, on: current) { [weak self, weak page] handled in
                MainActor.assumeIsolated {
                    guard !handled, let self, let page, self.selectedPage === page,
                        !page.accessLocked, !page.loading, page.committedURL == current,
                        self.dynamicEssentials.owns(item, from: id), self.dynamicEssentialProfile(for: id) == profile,
                        self.space(containingTab: id)?.id == owner.id, self.profile(forTab: target) == profile
                    else { return }
                    self.openEssentialTarget(url, in: owner.id, profile: profile)
                }
            }
            return
        }
        openEssentialTarget(url, in: owner.id, profile: profile)
    }

    private func openEssentialTarget(_ url: URL, in spaceID: UUID, profile: UUID) {
        selectSpace(spaceID)
        guard let index = workspace.spaceIndex(spaceID), !isSpaceLocked(spaceID) else { return }
        let owner = workspace.spaces[index]
        let target: UUID
        if let existing = owner.tabs.first(where: { $0.url == url && self.profile(forTab: $0.id) == profile }) {
            target = existing.id
        } else {
            target = workspace.appendNavigationTab(
                url, profileID: profile == owner.profileID ? nil : profile, inSpace: index)
        }
        if let tab = workspace.spaces[index].tabs.firstIndex(where: { $0.id == target }) {
            workspace.spaces[index].tabs[tab].keepsSourceProfile = true
        }
        selectTab(target)
        persist()
        librarySection = nil
        focusBrowser()
    }
}
