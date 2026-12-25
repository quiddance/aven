import AppKit
import AvenBridge
import AvenCore
import Combine
import UniformTypeIdentifiers

public typealias DownloadState = AvenCore.DownloadState
public typealias DownloadKind = AvenCore.DownloadKind
public typealias DownloadFilter = AvenCore.DownloadFilter

public typealias DownloadRecord = AvenCore.DownloadRecord

extension DownloadRecord {
    public var kind: DownloadKind {
        let type = UTType(filenameExtension: URL(fileURLWithPath: path.isEmpty ? name : path).pathExtension) ?? UTType(mimeType: mime)
        if type?.conforms(to: .image) == true { return .image }
        if type?.conforms(to: .movie) == true { return .video }
        if type?.conforms(to: .audio) == true { return .audio }
        if type?.conforms(to: .archive) == true { return .archive }
        if type?.conforms(to: .text) == true || type?.conforms(to: .pdf) == true || type?.conforms(to: .presentation) == true || type?.conforms(to: .spreadsheet) == true { return .document }
        return .other
    }
    public var previewURL: URL? {
        guard let path = previewPath(acceptsPath: { $0.hasPrefix("/") }) else { return nil }
        let url = URL(fileURLWithPath: path)
        return fileIdentity == DownloadIndex.identity(url) ? url : nil
    }

    public init?(snapshot: [String: Any]) {
        self.init(snapshot: snapshot, acceptsPath: { $0.hasPrefix("/") })
    }
}

public struct DownloadFlight: Identifiable {
    public let id = UUID()
    public let origin: NSPoint
    public let owner: ObjectIdentifier
}

@MainActor
public final class DownloadStore: ObservableObject {
    @Published public private(set) var items: [DownloadRecord] = []
    @Published public private(set) var recent: [DownloadRecord] = []
    @Published public private(set) var media: [DownloadRecord] = []
    @Published public private(set) var active: [DownloadRecord] = []
    @Published public private(set) var hasMore = false
    @Published public private(set) var failure: String?
    @Published public var flight: DownloadFlight?
    @Published public private(set) var selection: DownloadRecord?
    @Published public var filter = DownloadFilter() { didSet { if filter != oldValue { select(nil); reload() } } }
    private var index: DownloadCatalog?
    private var protectedProfiles = Set<UUID>()
    private var protectedDirectories = [UUID: URL]()
    private var watcher: DownloadFileWatcher?
    private var updates: [String: DownloadRecord] = [:]
    private var live: [String: DownloadRecord] = [:]
    private var flush: Task<Void, Never>?
    private var search: Task<Void, Never>?
    private var reconcile: Task<Void, Never>?
    private var queries = DownloadQueries()
    private var dragGate = DownloadDragGate()
    private var directoryRequest = UUID()
    private var watchedDirectories = Set<String>()
    private var activation: NSObjectProtocol?
    private var excludedProfiles = Set<UUID>()
    public var allPaused: Bool { DownloadActivity(active).allPaused }
    public var overallProgress: Double? { DownloadRecord.overallProgress(active) }
    public init(databaseURL: URL?, monitorFiles: Bool = true) {
        do { index = try DownloadCatalog(url: databaseURL) }
        catch { failure = "Could not open the downloads index: \(error.localizedDescription)" }
        if monitorFiles {
            watcher = DownloadFileWatcher { [weak self] in self?.reconcileFiles() }
        }
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcileFiles() }
        }
        reconcileFiles()
    }
    deinit { if let activation { NotificationCenter.default.removeObserver(activation) } }
    func protectProfiles(_ profiles: Set<UUID>) {
        protectedProfiles.formUnion(profiles)
        Task { await index?.protect(profiles) }
    }
    func openProtectedProfile(_ profile: UUID, directory: URL) async throws {
        guard let index else { throw SpaceStorageError.unavailable }
        await index.protect([profile])
        try await index.open(profile, at: directory.appendingPathComponent(".aven-private/Downloads.sqlite"))
        try await index.remountFiles(profile, directory: directory)
        protectedDirectories[profile] = directory
    }
    func closeProtectedProfile(_ profile: UUID) async {
        directoryRequest = UUID()
        if let directory = protectedDirectories.removeValue(forKey: profile) {
            watchedDirectories = watchedDirectories.filter {
                !$0.hasPrefix(directory.path + "/") && $0 != directory.path
            }
            watcher?.watch(Array(watchedDirectories))
        }
        updates = updates.filter { $0.value.profile != profile }
        live = live.filter { $0.value.profile != profile }
        _ = queries.reset()
        await index?.close(profile)
        await watcher?.finishPendingChanges()
    }
    func releaseProtectedProfile(_ profile: UUID, directory: URL) async throws {
        guard let index else { throw SpaceStorageError.unavailable }
        try await index.release(profile, at: directory.appendingPathComponent(".aven-private/Downloads.sqlite"))
        protectedProfiles.remove(profile)
        reload()
        await refreshAuxiliary(refreshDirectories: true)
    }
    func releaseLegacyProfile(_ profile: UUID) async {
        await index?.unprotectLegacy(profile)
        protectedProfiles.remove(profile)
        reload()
        await refreshAuxiliary(refreshDirectories: true)
    }
    public func select(_ record: DownloadRecord?) {
        selection = record.flatMap { excludedProfiles.contains($0.profile) ? nil : $0 }
    }
    func excludeProfiles(_ profiles: Set<UUID>) {
        guard excludedProfiles != profiles else { return }
        excludedProfiles = profiles
        items.removeAll { profiles.contains($0.profile) }
        recent.removeAll { profiles.contains($0.profile) }
        media.removeAll { profiles.contains($0.profile) }
        active = live.values.filter { !profiles.contains($0.profile) }.sorted { $0.started < $1.started }
        if let selection, profiles.contains(selection.profile) { self.selection = nil }
        failure = nil
        if filter.profile.map(profiles.contains) == true { filter.profile = nil }
        else { reload(reset: false) }
        Task { await refreshAuxiliary() }
    }
    fileprivate func verifiedURL(_ row: DownloadRecord, recentOnly: Bool) -> URL? {
        let list = recentOnly ? recent : items
        let accessible =
            !excludedProfiles.contains(row.profile)
            && (!protectedProfiles.contains(row.profile) || protectedDirectories[row.profile] != nil)
        let path = dragGate.file(
            for: row, in: recentOnly ? .recent : .downloads, current: list.first { $0.id == row.id },
            hasAccess: accessible, pendingUpdate: updates[row.id] != nil || live[row.id] != nil,
            acceptsPath: { $0.hasPrefix("/") && !$0.utf8.contains(0) },
            readableIdentity: { path in
                guard FileManager.default.isReadableFile(atPath: path) else { return nil }
                return DownloadIndex.identity(URL(fileURLWithPath: path))
            })
        return path.map { URL(fileURLWithPath: $0) }
    }

    public func receive(_ record: DownloadRecord) {
        guard !protectedProfiles.contains(record.profile) || protectedDirectories[record.profile] != nil else { return }
        if selection?.id == record.id, record.blocked { selection = record }
        updates[record.id] = record
        if record.state == .running { live[record.id] = record } else { live.removeValue(forKey: record.id) }
        active = live.values.filter { !excludedProfiles.contains($0.profile) }.sorted { $0.started < $1.started }
        guard flush == nil else { return }
        flush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            let records = Array(self.updates.values); self.updates.removeAll(); self.flush = nil
            do {
                for record in records { self.dragGate.begin(record.id) }
                try await self.index?.upsert(records)
                for record in records { self.dragGate.finish(record.id, succeeded: true) }
                // Publish a watch only after its record is durable. A concurrent
                // removal can otherwise replace the watch with an older index.
                let refresh = records.contains {
                    guard !$0.path.isEmpty else { return false }
                    let parent = URL(fileURLWithPath: $0.path).deletingLastPathComponent()
                    return !self.watchedDirectories.contains(parent.path)
                }
                await self.refreshAuxiliary(refreshDirectories: refresh)
                self.reload(reset: false)
            } catch {
                for record in records { self.dragGate.finish(record.id, succeeded: false) }
                self.failure = error.localizedDescription
            }
        }
    }
    public func remove(_ id: String) {
        if selection?.id == id { selection = nil }
        updates.removeValue(forKey: id); live.removeValue(forKey: id)
        active = live.values.filter { !excludedProfiles.contains($0.profile) }.sorted { $0.started < $1.started }
        dragGate.begin(id)
        Task {
            do {
                try await index?.remove(id)
                dragGate.finish(id, succeeded: true)
                await refreshAuxiliary(refreshDirectories: true)
                reload(reset: false)
            } catch {
                dragGate.finish(id, succeeded: false)
                failure = error.localizedDescription
            }
        }
    }
    public func saveScreenshot(_ png: Data, profile: UUID, host: String?, directory requestedDirectory: URL)
        async throws
    {
        guard let index else { throw CocoaError(.fileWriteUnknown) }
        let directory: URL
        if protectedProfiles.contains(profile) {
            guard let root = protectedDirectories[profile] else { throw SpaceStorageError.unavailable }
            directory = root.appendingPathComponent(".aven-private/Captures")
        } else {
            directory = requestedDirectory
        }
        let identifier = UUID().uuidString
        let name = "Screenshot \(identifier).png"
        let url = directory.appendingPathComponent(name)
        let files = FileManager.default
        var origin = URLComponents()
        origin.scheme = "https"
        origin.host = host
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try png.write(to: url, options: .atomic)
            try await index.upsert([
                DownloadRecord(
                    id: "capture:" + identifier, profile: profile, name: name, path: url.path,
                    source: host == nil ? "" : origin.string ?? "",
                    mime: "image/png", state: .complete, started: Date())
            ])
        } catch {
            try? files.removeItem(at: url)
            throw error
        }
        await refreshAuxiliary(refreshDirectories: true)
        reload(reset: false)
    }
    public func reload(reset: Bool = true) {
        let limit = reset ? DownloadIndex.pageSize : max(DownloadIndex.pageSize, items.count)
        if reset { items = []; hasMore = false }
        let token = queries.reset(), selected = filter, excluded = excludedProfiles
        search?.cancel()
        search = Task {
            do {
                let revision = dragGate.revision
                let rows = try await index?.search(selected, limit: limit, excluding: excluded) ?? []
                guard !Task.isCancelled, queries.isCurrent(token) else { return }
                guard dragGate.published(.downloads, at: revision) else { return }
                items = rows; hasMore = rows.count == limit
            } catch { if queries.isCurrent(token) { failure = error.localizedDescription } }
        }
    }
    public func loadMore() {
        guard let cursor = items.last, let token = queries.beginPage(hasMore: hasMore) else { return }
        let selected = filter, excluded = excludedProfiles
        Task {
            defer { queries.finishPage(token) }
            do {
                let rows = try await index?.search(selected, before: cursor, excluding: excluded) ?? []
                guard queries.isCurrent(token) else { return }
                items += rows; hasMore = rows.count == DownloadIndex.pageSize
            } catch { if queries.isCurrent(token) { failure = error.localizedDescription } }
        }
    }
    public func reconcileFiles() {
        reconcile?.cancel()
        reconcile = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            do {
                try await index?.reconcile()
                try Task.checkCancellation()
                await refreshAuxiliary(refreshDirectories: true)
                try Task.checkCancellation()
                reload(reset: false)
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }
    private func refreshAuxiliary(refreshDirectories: Bool = false) async {
        do {
            if refreshDirectories, let watcher {
                // List filters do not affect file monitoring. Only another
                // directory query or a protected profile close supersedes it.
                let request = UUID()
                directoryRequest = request
                let directories = try await index?.directories() ?? []
                guard !Task.isCancelled, request == directoryRequest else { return }
                watchedDirectories = Set(directories)
                watcher.watch(directories)
            }
            let token = queries.revision
            let revision = dragGate.revision
            let recent = try await index?.recent(excluding: excludedProfiles) ?? []
            guard queries.isCurrent(token) else { return }
            guard dragGate.published(.recent, at: revision) else { return }
            self.recent = recent
            var filter = DownloadFilter()
            filter.mediaOnly = true
            let media = try await index?.search(filter, limit: 500, excluding: excludedProfiles) ?? []
            guard queries.isCurrent(token) else { return }
            self.media = media
            if let id = selection?.id {
                let updated = try await index?.record(id)
                if !Task.isCancelled, selection?.id == id { selection = updated }
            }
        } catch { failure = error.localizedDescription }
    }
}

extension AvenStore {
    package func previewDownload(_ row: DownloadRecord) {
        guard librarySection == .downloads, mediaLibrary.preview == nil,
            let url = verifiedDownloadURL(row, recentOnly: false),
            let item = MediaItem(download: row, verifiedURL: url)
        else { return }
        downloads.select(row)
        mediaLibrary.openPreview(item)
    }

    package func currentPreviewURL(_ row: DownloadRecord) -> URL? {
        guard librarySection == .downloads, mediaLibrary.preview?.download == row, downloads.selection == row else {
            return nil
        }
        return verifiedDownloadURL(row, recentOnly: false)
    }

    package func verifiedDownloadURL(_ row: DownloadRecord, recentOnly: Bool) -> URL? {
        guard !isShutDown, workspace.profiles.contains(where: { $0.id == row.profile }),
            isProfileAccessible(row.profile)
        else { return nil }
        return downloads.verifiedURL(row, recentOnly: recentOnly)
    }
}
