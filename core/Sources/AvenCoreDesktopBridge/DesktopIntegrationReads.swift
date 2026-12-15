import AvenCore
import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

// API tokens never follow a server redirect or use the default cookie jar.
private final class LiveFetch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 40
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, response.url == request.url else {
            throw LiveFolderAPIError.unavailable
        }
        return (data, http)
    }
}

private final class LiveMailbox: @unchecked Sendable {
    let lock = NSLock()
    private var outcome: Result<[LiveFolderItem], Error>?
    func send(_ value: Result<[LiveFolderItem], Error>) {
        lock.lock()
        defer { lock.unlock() }
        outcome = value
    }
    func read() -> Result<[LiveFolderItem], Error>? {
        lock.lock()
        defer { lock.unlock() }
        return outcome
    }
}

final class DesktopIntegrationReads {
    private struct Preview {
        let profile: UUID
        let source: EssentialSource
        var state = EssentialPreviewState()
        var work: LiveWebsiteRead?
    }
    private struct Folder {
        let source: LiveFolderSource
        let request: LiveFolderRefreshPolicy.Request
        var website: LiveWebsiteRead?
        var mailbox: LiveMailbox?
        var task: Task<Void, Never>?
    }
    private enum Read {
        case preview(UUID, Preview)
        case discovery(UUID, UUID, UUID, URL, LiveFolderSource)
        case website(UUID)
    }
    private var pending: (id: UUID, read: Read, started: Date)?
    private var previews: [UUID: Preview] = [:]
    private var hovered: UUID?
    private var folders: [UUID: Folder] = [:]
    private var checked: [UUID: Date] = [:]
    private var forced: Set<UUID> = []
    private var discovery: [UUID: Date] = [:]
    private var refresh = LiveFolderRefreshPolicy()
    var status: [UUID: String] = [:]

    deinit { for job in folders.values { job.task?.cancel() } }

    func invalidate(_ tab: UUID) {
        previews[tab] = nil
        if hovered == tab { hovered = nil }
        if case .preview(let id, _) = pending?.read, id == tab { pending = nil }
    }

    func prune(_ owner: DesktopWorkspace) {
        let spaces =
            owner.snapshot?.spaces.filter { owner.spaceIsAccessible($0.id) && owner.profileIsAccessible($0.profileID) }
            ?? []
        for (id, entry) in previews
        where !spaces.contains(where: { space in
            guard space.profileID == entry.profile else { return false }
            return space.tabs.contains { tab in
                tab.id == id
                    && (space.dynamicEssentials ?? .init()).source(for: tab, playerMatchesProfile: true) == entry.source
            }
        }) { invalidate(id) }
        for job in folders.values
        where !spaces.contains(where: { space in
            space.profileID == job.source.profileID
                && space.folders.contains {
                    $0.id == job.request.folder && $0.live?.revision == job.source.revision
                        && $0.live?.connectionID == job.source.connectionID
                }
        }) { retire(job.source) }
    }

    func schedule(_ source: LiveFolderSource) {
        forced.insert(source.connectionID)
        status[source.connectionID] = "Refresh queued"
    }

    func retire(_ source: LiveFolderSource) {
        let id = source.connectionID
        if let job = folders.removeValue(forKey: id) {
            job.task?.cancel()
            refresh.finish(job.request)
        }
        if case .website(let current) = pending?.read, current == id { pending = nil }
        forced.remove(id)
        checked[id] = nil
        status[id] = nil
    }

    func preview(_ input: IntegrationData, spaces: [AvenSpace]) throws -> IntegrationData {
        guard let id = input.id("id"),
            let space = spaces.first(where: { $0.tabs.contains(where: { $0.id == id && $0.isEssential }) }),
            let tab = space.tabs.first(where: { $0.id == id })
        else { return [:] }
        if input.string("op") == "options" {
            guard let source = EssentialSource(tab: tab) else { return [:] }
            var data = DesktopIntegrations.options(tab)
            data["title"] = source.service.name
            data["space"] = space.id.uuidString
            data["profile"] = space.profileID.uuidString
            data["filters"] = source.service.filters.map { ["id": $0.rawValue, "name": $0.name] }
            return data
        }
        let prefs = space.dynamicEssentials ?? .init()
        guard let source = prefs.source(for: tab, playerMatchesProfile: true) else {
            invalidate(id)
            return [:]
        }
        if previews[id]?.source != source || previews[id]?.profile != space.profileID { invalidate(id) }
        let op = input.string("op")
        if op == "retry" { previews[id]?.state.attempted = nil }
        if op == "preview" || op == "retry" {
            if previews[id]?.state.attempted == nil
                || (previews[id]?.state.attempted?.timeIntervalSinceNow ?? 0) <= -Double(prefs.refreshMinutes * 60)
            {
                hovered = id
            }
        }
        let state = previews[id]?.state ?? .init()
        if op == "open" {
            guard let item = state.items.first(where: { $0.url.absoluteString == input.string("url") }),
                source.acceptsItem(item.url)
            else { throw WorkspaceStatus.invalid }
            return ["open": source.navigationURL(for: item.url).absoluteString, "profile": space.profileID.uuidString]
        }
        let count = prefs.badges ? state.items.count : 0
        if op == "badge" { return ["count": count] }
        var result = DesktopIntegrations.options(tab)
        result["title"] = source.service.name
        result["count"] = count
        result["music"] = source.service.music
        let loading = source.service.music ? "Open the player to see what’s playing." : "Checking for updates…"
        result["message"] = state.message ?? state.mediaTitle ?? (state.checked == nil ? loading : "")
        result["artist"] = state.mediaArtist ?? ""
        result["space"] = space.id.uuidString
        result["profile"] = space.profileID.uuidString
        result["filters"] = source.service.filters.map { ["id": $0.rawValue, "name": $0.name] }
        result["items"] = state.items.map { ["name": $0.title, "subtitle": $0.detail, "url": $0.url.absoluteString] }
        return result
    }

    private func begin(_ read: Read, profile: UUID, url: URL, existing: UUID? = nil) -> IntegrationData {
        let ticket = UUID()
        pending = (ticket, read, Date())
        var job: IntegrationData = [
            "ticket": ticket.uuidString, "profile": profile.uuidString, "url": url.absoluteString,
        ]
        if let existing { job["existing"] = existing.uuidString }
        return job
    }

    private var open = Set<UUID>()
    func tick(_ input: IntegrationData, owner: DesktopWorkspace, spaces: [AvenSpace]) throws -> IntegrationData {
        prune(owner)
        if input.string("op") == "result" {
            guard let work = pending, work.id == input.id("ticket") else { return [:] }
            pending = nil
            let snapshot = (input["snapshot"] as? IntegrationData).flatMap { raw -> EssentialPageSnapshot? in
                guard let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
                return try? JSONDecoder().decode(EssentialPageSnapshot.self, from: bytes)
            }
            return try publish(work.read, snapshot: snapshot, owner: owner, spaces: spaces)
        }
        if let work = pending {
            if Date().timeIntervalSince(work.started) < 30 { return [:] }
            pending = nil
            return try publish(work.read, snapshot: nil, owner: owner, spaces: spaces)
        }
        let pages = input["pages"] as? [IntegrationData] ?? []
        open = Set(pages.compactMap { $0.id("id") })
        discovery = discovery.filter { open.contains($0.key) }
        for space in spaces {
            let preferences =
                owner.snapshot?.profiles.first { $0.id == space.profileID }?.preferences?.liveFolders ?? .init()
            for folder in space.folders {
                guard let source = folder.live, !source.paused, source.isValid else { continue }
                let id = source.connectionID
                if let job = folders[id] {
                    if let result = job.mailbox?.read() {
                        switch result {
                        case .success(let items): return try finish(job, items: items, owner: owner)
                        case .failure(let error): fail(job, error)
                        }
                    }
                    continue
                }
                guard folders.count < 3,
                    let request = refresh.begin(
                        folder: folder.id, profile: space.profileID, source: source,
                        preferences: preferences, checked: checked[id], force: forced.contains(id), now: Date())
                else { continue }
                forced.remove(id)
                var job = Folder(source: source, request: request)
                status[id] = "Refreshing…"
                do {
                    if source.sessionURL != nil {
                        job.website = try LiveWebsiteRead(source)
                    } else {
                        if space.protection != nil && source.service != .feeds { throw LiveFolderAPIError.credentials }
                        let mailbox = LiveMailbox()
                        job.mailbox = mailbox
                        job.task = Task.detached(priority: .utility) {
                            do {
                                let credential = try source.service == .feeds ? nil : DesktopLiveSecrets(source).load()
                                let client = LiveFetch()
                                let items = try await LiveFolderAPI.load(source, credential: credential) { request in
                                    try await client.fetch(request)
                                }
                                mailbox.send(.success(items))
                            } catch { mailbox.send(.failure(error)) }
                        }
                    }
                    folders[id] = job
                } catch { fail(job, error) }
            }
        }
        let priority = hovered
        hovered = nil
        if let priority, let next = selectPreview(owner, spaces, pages: pages, only: priority) { return next }
        for (id, job) in folders {
            if let next = job.website?.next, let profile = job.source.profileID {
                return begin(.website(id), profile: profile, url: next.url)
            }
        }
        if let next = selectPreview(owner, spaces, pages: pages, only: nil) { return next }
        for page in pages {
            guard let id = page.id("id"), let url = URL(string: page.string("url")),
                let space = spaces.first(where: { $0.tabs.contains(where: { $0.id == id && $0.url == url }) }),
                page.id("profile") == space.profileID, let source = LiveFolderWebsiteQuery.source(for: url),
                let profile = owner.snapshot?.profiles.first(where: { $0.id == space.profileID }),
                !space.folders.contains(where: { $0.live?.service == source.service }),
                (discovery[id] ?? .distantPast).timeIntervalSinceNow < -300
            else { continue }
            let prefs = profile.preferences?.liveFolders ?? .init()
            guard prefs.automaticConnections != false, prefs.automaticRefresh else { continue }
            discovery[id] = Date()
            return begin(
                .discovery(space.id, space.profileID, id, url, source), profile: space.profileID, url: url, existing: id
            )
        }
        return [:]
    }

    private func selectPreview(_ owner: DesktopWorkspace, _ spaces: [AvenSpace], pages: [IntegrationData], only: UUID?)
        -> IntegrationData?
    {
        for space in spaces {
            let prefs = space.dynamicEssentials ?? .init()
            for tab in space.tabs where tab.isEssential && (only == nil || only == tab.id) {
                let page = pages.first { $0.id("id") == tab.id && $0.id("profile") == space.profileID }
                guard let source = prefs.source(for: tab, playerMatchesProfile: true) else { continue }
                var entry = previews[tab.id] ?? Preview(profile: space.profileID, source: source)
                let existing = page.flatMap { URL(string: $0.string("url")) }.map(source.acceptsPage) == true
                if source.service.music && !existing {
                    entry.state = EssentialPreviewState()
                    entry.state.message = "Open the player to see what’s playing."
                    previews[tab.id] = entry
                    continue
                }
                if let work = entry.work, let url = work.next?.url {
                    return begin(.preview(tab.id, entry), profile: space.profileID, url: url)
                }
                guard (only != nil || prefs.automaticRefresh || source.service.music),
                    (entry.state.due(prefs, now: Date()) || only == tab.id)
                else { continue }
                entry.state.attempted = Date()
                if let feed = source.workFeed(
                    connections: owner.snapshot?.profiles.first {
                        $0.id == space.profileID
                    }?.preferences?.liveFolderSources ?? []), let work = try? LiveWebsiteRead(feed),
                    let url = work.next?.url
                {
                    entry.work = work
                    previews[tab.id] = entry
                    return begin(.preview(tab.id, entry), profile: space.profileID, url: url)
                }
                previews[tab.id] = entry
                return begin(
                    .preview(tab.id, entry), profile: space.profileID, url: source.requestURL,
                    existing: source.service.music ? tab.id : nil)
            }
        }
        return nil
    }

    private func publish(_ read: Read, snapshot: EssentialPageSnapshot?, owner: DesktopWorkspace, spaces: [AvenSpace])
        throws -> IntegrationData
    {
        switch read {
        case .preview(let id, var entry):
            guard previews[id]?.profile == entry.profile, previews[id]?.source == entry.source else { return [:] }
            do {
                guard let snapshot else { throw SmartPageFailure.unavailable }
                let page: EssentialPageSnapshot
                if var work = entry.work {
                    try work.accept(snapshot) { $0 }
                    if work.next != nil {
                        entry.work = work
                        previews[id] = entry
                        return [:]
                    }
                    page = entry.source.workSnapshot(try work.result().0)
                } else {
                    page = snapshot
                }
                entry.state = try EssentialPreviewState(snapshot: page, source: entry.source, now: Date())
            } catch {
                entry.state.fail(error, source: entry.source, now: Date())
                if entry.source.service.music && entry.state.mediaTitle == nil {
                    entry.state.message = "Open the player to see what’s playing."
                }
            }
            entry.work = nil
            for (peer, old) in previews where old.source == entry.source && old.profile == entry.profile {
                previews[peer] = entry
            }
            return ["changed": true]
        case .website(let id):
            guard var job = folders[id], var website = job.website else { return [:] }
            do {
                guard let snapshot else { throw SmartPageFailure.unavailable }
                // The browser replaces account identifiers with SHA-256 before IPC.
                try website.accept(snapshot) { $0 }
                job.website = website
                folders[id] = job
                if website.next == nil {
                    let (items, removed, identity) = try website.result()
                    return try finish(job, items: items, removed: removed, identity: identity, owner: owner)
                }
            } catch { fail(job, error) }
        case .discovery(let space, let profile, let tab, let url, let source):
            guard let snapshot, !snapshot.signedOut, snapshot.signedIn == true, snapshot.account?.isEmpty == false,
                snapshot.url == url, let current = spaces.first(where: { $0.id == space && $0.profileID == profile }),
                current.tabs.contains(where: { $0.id == tab && $0.url == url }),
                !current.folders.contains(where: { $0.live?.service == source.service }),
                let value = owner.snapshot?.profiles.first(where: { $0.id == profile })
            else { return [:] }
            let prefs = value.preferences?.liveFolders ?? .init()
            guard prefs.automaticConnections != false, prefs.automaticRefresh else { return [:] }
            let saved = value.preferences?.liveFolderSources.first { $0.service == source.service }
            guard saved == nil || (saved?.sessionURL == source.sessionURL && saved?.paused == false) else { return [:] }
            let changed = try owner.mutate { $0.configureLiveFolder(saved ?? source, inSpace: space) != nil }
            return ["changed": changed]
        }
        return [:]
    }

    private func finish(
        _ job: Folder, items: [LiveFolderItem], removed: Set<String> = [], identity: String? = nil,
        owner: DesktopWorkspace
    ) throws -> IntegrationData {
        let id = job.source.connectionID
        guard let profile = job.source.profileID, refresh.accepts(job.request, profile: profile, source: job.source)
        else { return [:] }
        defer { refresh.finish(job.request); folders[id] = nil; checked[id] = Date() }
        let changed = try owner.mutate {
            $0.publishLiveItems(
                items, removed: removed, identity: identity, source: job.source, profile: profile, open: open)
        }
        status[id] = items.count == 1 ? "Up to date · 1 item" : "Up to date · \(items.count) items"
        return ["changed": changed]
    }

    private func fail(_ job: Folder, _ error: Error) {
        let id = job.source.connectionID
        if case LiveFolderAPIError.rateLimited = error { refresh.rateLimited(job.request, now: Date()) }
        refresh.finish(job.request)
        checked[id] = Date()
        folders[id] = nil
        switch error {
        case SmartPageFailure.signedOut: status[id] = "Sign in to refresh this folder."
        case SmartPageFailure.accountChanged: status[id] = "The account changed. Check the connection."
        default: status[id] = (error as? LiveFolderAPIError ?? .unavailable).localizedDescription
        }
    }
}
