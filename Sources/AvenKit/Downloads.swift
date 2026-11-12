import AppKit
import AvenBridge
import Combine
import UniformTypeIdentifiers

public enum DownloadState: Int, Codable, Sendable { case running, complete, cancelled, interrupted }
public enum DownloadKind: String, CaseIterable, Codable, Sendable { case all, image, video, audio, document, archive, other }
public struct DownloadFilter: Equatable, Sendable {
    public var mediaOnly = false
    public var query = ""
    public var kind: DownloadKind = .all
    public var profile: UUID?
    public var state: DownloadState?
    public init() {}
}
public struct DownloadRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var profile: UUID
    public var name: String
    public var path: String
    public var source: String
    public var mime: String
    public var state: DownloadState
    public var started: Date
    public var received: Int64 = 0
    public var total: Int64 = 0
    public var speed: Int64 = 0
    public var paused = false
    public var canResume = false
    public var blocked = false
    var fileIdentity: String?
    public var kind: DownloadKind {
        let type = UTType(filenameExtension: URL(fileURLWithPath: path.isEmpty ? name : path).pathExtension) ?? UTType(mimeType: mime)
        if type?.conforms(to: .image) == true { return .image }
        if type?.conforms(to: .movie) == true { return .video }
        if type?.conforms(to: .audio) == true { return .audio }
        if type?.conforms(to: .archive) == true { return .archive }
        if type?.conforms(to: .text) == true || type?.conforms(to: .pdf) == true || type?.conforms(to: .presentation) == true || type?.conforms(to: .spreadsheet) == true { return .document }
        return .other
    }
    public var host: String { URL(string: source)?.host ?? "" }
    public var isScreenshot: Bool { id.hasPrefix("capture:") }
    public var progress: Double? { total > 0 ? min(1, Double(received) / Double(total)) : nil }
    public var previewURL: URL? {
        guard state == .complete, !blocked, path.hasPrefix("/"), let fileIdentity else { return nil }
        let url = URL(fileURLWithPath: path)
        return DownloadIndex.identity(url) == fileIdentity ? url : nil
    }
    public init(id: String, profile: UUID, name: String, path: String, source: String, mime: String, state: DownloadState, started: Date) {
        self.id = id; self.profile = profile; self.name = name; self.path = path; self.source = source
        self.mime = mime; self.state = state; self.started = started
    }
    public init?(snapshot: [String: Any]) {
        guard let id = snapshot["id"] as? String, let profileText = snapshot["profile"] as? String, let profile = UUID(uuidString: profileText),
              id.hasPrefix(profileText + ":"), UUID(uuidString: String(id.dropFirst(profileText.count + 1))) != nil,
              let name = snapshot["name"] as? String, let path = snapshot["path"] as? String,
              path.isEmpty || path.hasPrefix("/"), let source = snapshot["source"] as? String,
              let mime = snapshot["mime"] as? String, let state = (snapshot["state"] as? NSNumber).flatMap({ DownloadState(rawValue: $0.intValue) }),
              let time = snapshot["started"] as? NSNumber, time.doubleValue.isFinite else { return nil }
        self.init(id: id, profile: profile, name: name.isEmpty ? "Download" : name, path: path, source: source, mime: mime, state: state, started: Date(timeIntervalSince1970: time.doubleValue))
        received = max(0, (snapshot["received"] as? NSNumber)?.int64Value ?? 0)
        total = max(0, (snapshot["total"] as? NSNumber)?.int64Value ?? 0)
        speed = max(0, (snapshot["speed"] as? NSNumber)?.int64Value ?? 0)
        paused = (snapshot["paused"] as? NSNumber)?.boolValue ?? false
        canResume = (snapshot["canResume"] as? NSNumber)?.boolValue ?? false
        blocked = (snapshot["blocked"] as? NSNumber)?.boolValue ?? false
    }
}

public struct DownloadFlight: Identifiable { public let id = UUID(); public let origin: NSPoint }

@MainActor
public final class DownloadStore: ObservableObject {
    @Published public private(set) var items: [DownloadRecord] = []
    @Published public private(set) var recent: [DownloadRecord] = []
    @Published public private(set) var active: [DownloadRecord] = []
    @Published public private(set) var hasMore = false
    @Published public private(set) var failure: String?
    @Published public var flight: DownloadFlight?
    @Published public private(set) var selection: DownloadRecord?
    @Published public var filter = DownloadFilter() { didSet { if filter != oldValue { select(nil); reload() } } }
    private var index: DownloadIndex?
    private var watcher: DownloadFileWatcher?
    private var updates: [String: DownloadRecord] = [:]
    private var live: [String: DownloadRecord] = [:]
    private var flush: Task<Void, Never>?
    private var search: Task<Void, Never>?
    private var reconcile: Task<Void, Never>?
    private var generation = 0
    private var loading = false
    private var watchedDirectories = Set<String>()
    private var activation: NSObjectProtocol?
    public var overallProgress: Double? {
        guard !active.isEmpty, active.allSatisfy({ $0.total > 0 }) else { return nil }
        return min(1, active.reduce(0) { $0 + Double($1.received) } / active.reduce(0) { $0 + Double($1.total) })
    }
    public init(databaseURL: URL?) {
        do { index = try DownloadIndex(url: databaseURL) }
        catch { failure = "Could not open the downloads index: \(error.localizedDescription)" }
        watcher = DownloadFileWatcher { [weak self] in self?.reconcileFiles() }
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcileFiles() }
        }
        reconcileFiles()
    }
    deinit { if let activation { NotificationCenter.default.removeObserver(activation) } }
    public func select(_ record: DownloadRecord?) { selection = record }
    public func receive(_ record: DownloadRecord) {
        if selection?.id == record.id, record.blocked { selection = record }
        updates[record.id] = record
        if !record.path.isEmpty {
            let directory = URL(fileURLWithPath: record.path).deletingLastPathComponent().path
            if watchedDirectories.insert(directory).inserted { watcher?.watch(Array(watchedDirectories)) }
        }
        if record.state == .running { live[record.id] = record } else { live.removeValue(forKey: record.id) }
        active = live.values.sorted { $0.started < $1.started }
        guard flush == nil else { return }
        flush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            let records = Array(self.updates.values); self.updates.removeAll(); self.flush = nil
            do { try await self.index?.upsert(records); await self.refreshAuxiliary(); self.reload(reset: false) }
            catch { self.failure = error.localizedDescription }
        }
    }
    public func remove(_ id: String) {
        if selection?.id == id { selection = nil }
        updates.removeValue(forKey: id); live.removeValue(forKey: id); active = Array(live.values)
        Task { do { try await index?.remove(id); await refreshAuxiliary(); reload(reset: false) } catch { failure = error.localizedDescription } }
    }
    public func saveScreenshot(_ png: Data, profile: UUID, host: String?, directory: URL) async throws {
        guard let index else { throw CocoaError(.fileWriteUnknown) }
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
        generation += 1
        let token = generation, selected = filter
        search?.cancel(); loading = false
        search = Task {
            do {
                let rows = try await index?.search(selected, limit: limit) ?? []
                guard !Task.isCancelled, token == generation else { return }
                items = rows; hasMore = rows.count == limit
            } catch { if token == generation { failure = error.localizedDescription } }
        }
    }
    public func loadMore() {
        guard hasMore, !loading, let cursor = items.last else { return }
        loading = true
        let token = generation, selected = filter
        Task {
            defer { if token == generation { loading = false } }
            do {
                let rows = try await index?.search(selected, before: cursor) ?? []
                guard token == generation else { return }
                items += rows; hasMore = rows.count == DownloadIndex.pageSize
            } catch { failure = error.localizedDescription }
        }
    }
    public func reconcileFiles() {
        reconcile?.cancel()
        reconcile = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            do { try await index?.reconcile(); await refreshAuxiliary(refreshDirectories: true); reload(reset: false) }
            catch is CancellationError {}
            catch { failure = error.localizedDescription }
        }
    }
    private func refreshAuxiliary(refreshDirectories: Bool = false) async {
        do {
            recent = try await index?.recent() ?? []
            if let id = selection?.id {
                let updated = try await index?.record(id)
                if selection?.id == id { selection = updated }
            }
            if refreshDirectories {
                watchedDirectories = Set(try await index?.directories() ?? [])
                watcher?.watch(Array(watchedDirectories))
            }
        } catch { failure = error.localizedDescription }
    }
}
