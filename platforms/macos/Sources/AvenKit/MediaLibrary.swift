import AppKit
import AvenMediaScan
import Combine
import UniformTypeIdentifiers

public struct MediaItem: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable, Equatable { case text, image, video, audio, file }
    public enum Content: Hashable, Sendable { case text(String), image(Data), file(URL, identity: String) }
    public let id: String
    public let title: String
    public let source: String
    public let kind: Kind
    public let content: Content
    public let date: Date
    package private(set) var download: DownloadRecord?
    public var clipboardID: UUID?
    public var expiresAt: Date?
    public var temporary: Bool { expiresAt != nil }
    public var fileURL: URL? {
        guard case .file(let url, let identity) = content, DownloadIndex.identity(url) == identity else { return nil }
        return url
    }
    public var text: String? { if case .text(let text) = content { return text }; return nil }
    @MainActor
    package func isAvailable(in store: AvenStore) -> Bool {
        guard expiresAt.map({ $0 > Date() }) ?? true else { return false }
        guard let clipboardID else { return true }
        return store.clipboard.visible(in: store).contains { $0.id == clipboardID }
    }

    public func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || source.localizedStandardContains(query)
            || (text?.localizedStandardContains(query) ?? false)
    }
    public static func file(_ url: URL, source: String) -> MediaItem? {
        guard
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .contentModificationDateKey,
            ]),
            values.isRegularFile == true, values.isSymbolicLink != true, let identity = DownloadIndex.identity(url)
        else { return nil }
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
        let kind: Kind =
            type?.conforms(to: .image) == true
            ? .image
            : type?.conforms(to: .movie) == true ? .video : type?.conforms(to: .audio) == true ? .audio : .file
        return MediaItem(
            id: url.standardizedFileURL.path, title: url.lastPathComponent, source: source, kind: kind,
            content: .file(url, identity: identity), date: values.contentModificationDate ?? .distantPast)
    }
    init?(download: DownloadRecord, verifiedURL: URL) {
        guard let identity = download.fileIdentity else { return nil }
        self.init(
            id: "download:" + UUID().uuidString, title: download.name, source: "Downloads", kind: .file,
            content: .file(verifiedURL, identity: identity), date: download.started)
        self.download = download
    }

    public init(clipboard entry: ClipboardEntry) {
        id = entry.id.uuidString
        clipboardID = entry.id
        expiresAt = entry.expiresAt
        source = "Clipboard"
        date = entry.createdAt
        switch entry.content {
        case .text(let text):
            title = entry.isTemporary ? "Temporary text" : String(text.prefix(160))
            kind = .text; content = .text(text)
        case .image(let data): title = "Copied image"; kind = .image; content = .image(data)
        case .file(let url, let identity):
            let file = Self.file(url, source: source)
            title = url.lastPathComponent; kind = file?.kind ?? .file; content = .file(url, identity: identity)
        }
    }
    private init(id: String, title: String, source: String, kind: Kind, content: Content, date: Date) {
        self.id = id; self.title = title; self.source = source; self.kind = kind; self.content = content;
        self.date = date
    }
}

public struct MediaScan: Sendable {
    public var items: [MediaItem]
    public var unavailable: [String]
    public var limited: Bool
    public private(set) var notice: String?

    public static func scan(_ roots: [URL]) -> MediaScan {
        var result = MediaScan(items: [], unavailable: [], limited: false)
        var paths = Set<String>()
        var budget = AvenMediaScanBudget()
        for root in roots {
            guard !Task.isCancelled else { break }
            guard FileManager.default.fileExists(atPath: root.path) else {
                result.unavailable.append(root.lastPathComponent)
                continue
            }
            let keys: [URLResourceKey] = [
                .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .contentModificationDateKey,
            ]
            guard
                let iterator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants],
                    errorHandler: { _, _ in
                        if !result.unavailable.contains(root.lastPathComponent) {
                            result.unavailable.append(root.lastPathComponent)
                        }
                        return true
                    })
            else { result.unavailable.append(root.lastPathComponent); continue }
            for case let url as URL in iterator {
                if Task.isCancelled { break }
                guard AvenMediaScanVisit(&budget) else { break }
                guard paths.insert(url.standardizedFileURL.path).inserted,
                    let item = MediaItem.file(url, source: root.lastPathComponent), item.kind != .file
                else { continue }
                result.items.append(item)
            }
            if budget.entries_limited { break }
        }
        result.items.sort { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        let retained = AvenMediaScanRetain(&budget, result.items.count)
        result.limited = budget.entries_limited || budget.files_limited
        var warnings: [String] = []
        if !result.unavailable.isEmpty {
            warnings.append(
                "Couldn’t read " + result.unavailable.joined(separator: ", ")
                    + ". Check the folders and access in System Settings.")
        }
        if budget.entries_limited {
            warnings.append("Folder scan stopped after 50,000 entries.")
        }
        if budget.files_limited {
            result.items.removeSubrange(retained...)
            warnings.append("Showing the 2,000 most recent files found in these folders.")
        }
        result.notice = warnings.isEmpty ? nil : warnings.joined(separator: " ")
        return result
    }
}

@MainActor
public final class MediaLibrary: ObservableObject {
    @Published public private(set) var files: [MediaItem] = []
    @Published public private(set) var loading = false
    @Published public private(set) var notice: String?
    public var scanStatus: String {
        if loading { return "Loading media…" }
        return notice ?? ""
    }
    @Published public var preview: MediaItem? {
        didSet {
            if let preview { previewDismissalAnimated = true; previewClipboardID = preview.clipboardID }
        }
    }
    public private(set) var previewDismissalAnimated = true
    @Published public private(set) var previewResetID = UUID()
    public private(set) var previewOpeningScreenPoint: NSPoint?
    public private(set) var previewClipboardID: UUID?
    private let roots: [URL]
    private var scan: Task<MediaScan, Never>?
    public init(roots: [URL]? = nil) {
        self.roots =
            roots
            ?? [.picturesDirectory, .moviesDirectory, .musicDirectory, .downloadsDirectory, .desktopDirectory]
            .compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
    }
    public func refresh() async {
        guard !loading else { return }
        loading = true
        let roots = roots
        let task = Task.detached(priority: .utility) { MediaScan.scan(roots) }
        scan = task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        loading = false
        guard !Task.isCancelled else { return }
        files = result.items
        notice = result.notice
    }
    public func openPreview(_ item: MediaItem, screenPoint: NSPoint? = nil) {
        previewOpeningScreenPoint = screenPoint; preview = item
    }
    public func closePreview(animated: Bool = true) {
        previewDismissalAnimated = animated
        // Privacy invalidation also discards an exit that is already animating.
        if !animated { previewResetID = UUID(); previewClipboardID = nil }
        preview = nil
    }
    func shutdown() { scan?.cancel(); closePreview(animated: false) }
}
