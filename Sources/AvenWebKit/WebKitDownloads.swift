import AvenCore
import Combine
import Darwin
import Foundation
import UniformTypeIdentifiers
import WebKit

@MainActor
package final class WebKitDownloads: NSObject, ObservableObject, WKDownloadDelegate {
    private struct Transfer {
        let download: WKDownload
        let id: String
        var progress: NSKeyValueObservation?
        var canRequestPause = false
    }

    private struct Resume {
        let view: WKWebView
        let data: Data
        let canRequestPause: Bool
    }

    @Published package private(set) var items: [DownloadRecord] = []
    @Published package private(set) var catalogError: String?
    @Published private var failures: [String: String] = [:]
    private var active: [ObjectIdentifier: Transfer] = [:]
    private var resuming: Set<String> = []
    private var paused: [String: Resume] = [:]
    private let fileRoot: URL
    private let stagingRoot: URL
    private let catalog: URL
    private let isPrivate: Bool
    private var discarded = false
    private var canSave = true

    init(isPrivate: Bool, directory: URL? = nil) {
        self.isPrivate = isPrivate
        let files = FileManager.default
        if let directory {
            fileRoot = directory
            stagingRoot = directory.appending(path: "In Progress", directoryHint: .isDirectory)
            catalog = directory.appending(path: "index.json")
        } else if isPrivate {
            fileRoot = files.temporaryDirectory.appending(
                path: Self.privatePrefix + UUID().uuidString, directoryHint: .isDirectory)
            stagingRoot = fileRoot
            catalog = fileRoot.appending(path: "index.json")
        } else {
            let documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            var subdirectory = "Aven"
            #if DEBUG && os(iOS)
                if let raw = ProcessInfo.processInfo.environment["AVEN_UI_TEST_WORKSPACE"],
                    let testID = UUID(uuidString: raw)
                {
                    subdirectory = "UITests/\(testID.uuidString)"
                }
            #endif
            fileRoot = documents.appending(
                path: subdirectory == "Aven" ? "Downloads" : subdirectory + "/Downloads",
                directoryHint: .isDirectory)
            let metadata = support.appending(path: subdirectory + "/Downloads", directoryHint: .isDirectory)
            stagingRoot = metadata.appending(path: "In Progress", directoryHint: .isDirectory)
            catalog = metadata.appending(path: "index.json")
        }
        super.init()
        #if os(iOS)
            if !isPrivate, directory == nil { Self.removeAbandonedPrivateDownloads() }
        #endif
        loadCatalog()
    }

    private static let privatePrefix = "Aven Private "

    private static func removeAbandonedPrivateDownloads() {
        let files = FileManager.default
        let candidates =
            (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for candidate in candidates where candidate.lastPathComponent.hasPrefix(privatePrefix) {
            guard UUID(uuidString: String(candidate.lastPathComponent.dropFirst(privatePrefix.count))) != nil else {
                continue
            }
            try? files.removeItem(at: candidate)
        }
    }

    func add(_ download: WKDownload, profile: UUID) {
        guard !discarded else {
            download.cancel(nil)
            return
        }
        let id = UUID().uuidString
        let source = download.originalRequest?.url.flatMap(Self.shareableSource)?.absoluteString ?? ""
        items.insert(
            DownloadRecord(
                id: id, profile: profile, name: "Download", path: "", source: source, mime: "", state: .running,
                started: Date()),
            at: 0)
        attach(download, to: id)
        persist()
    }

    package func matching(_ filter: DownloadFilter) -> [DownloadRecord] {
        let query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            (filter.profile == nil || item.profile == filter.profile)
                && (filter.state == nil || item.state == filter.state)
                && (query.isEmpty || item.name.localizedCaseInsensitiveContains(query)
                    || item.source.localizedCaseInsensitiveContains(query))
                && matchesKind(item, filter: filter)
        }
    }

    private func matchesKind(_ item: DownloadRecord, filter: DownloadFilter) -> Bool {
        if !filter.mediaOnly && filter.kind == .all { return true }
        let kind = item.webKitKind
        if filter.mediaOnly && ![.image, .video, .audio].contains(kind) { return false }
        return filter.kind == .all || filter.kind == kind
    }

    package func verifiedURL(for item: DownloadRecord) -> URL? {
        guard let current = items.first(where: { $0.id == item.id }),
            !discarded, let path = current.previewPath(acceptsPath: { !$0.isEmpty }),
            let file = fileURL(in: fileRoot, id: current.id, path: path),
            current.fileIdentity == Self.identity(file)
        else { return nil }
        return file
    }

    package func failure(for id: String) -> String? { failures[id] }

    package func canPause(_ id: String) -> Bool {
        active.values.contains {
            $0.id == id && $0.canRequestPause && $0.download.webView != nil
                && $0.download.progress.completedUnitCount > 0
        }
    }

    package func pause(_ id: String) {
        guard canPause(id), let transfer = active.values.first(where: { $0.id == id }),
            let view = transfer.download.webView
        else { return }
        _ = detach(transfer.download)
        resuming.insert(id)
        update(id) { $0.paused = true }
        transfer.download.cancel { [weak self] data in
            guard let self, self.resuming.remove(id) != nil else { return }
            if let data {
                self.paused[id] = Resume(view: view, data: data, canRequestPause: transfer.canRequestPause)
                self.update(id) { $0.canResume = true }
            } else {
                self.removePartial(id)
                self.fail(id, message: "This server could not resume the download.")
            }
            self.persist()
        }
    }

    package func resume(_ id: String) {
        guard let saved = paused.removeValue(forKey: id) else { return }
        resuming.insert(id)
        failures[id] = nil
        update(id) {
            $0.state = .running
            $0.paused = false
            $0.canResume = false
        }
        saved.view.resumeDownload(fromResumeData: saved.data) { [weak self] download in
            guard let self, self.resuming.remove(id) != nil else {
                download.cancel(nil)
                return
            }
            self.attach(download, to: id, canRequestPause: saved.canRequestPause)
        }
        persist()
    }

    package func cancel(_ id: String) {
        guard items.contains(where: { $0.id == id && ($0.state == .running || $0.canResume) }) else { return }
        paused[id] = nil
        resuming.remove(id)
        update(id) {
            $0.state = .cancelled
            $0.paused = false
            $0.canResume = false
        }
        persist()
        if let transfer = active.values.first(where: { $0.id == id }) {
            _ = detach(transfer.download)
            transfer.download.cancel { [weak self] _ in self?.removePartial(id) }
        } else {
            removePartial(id)
        }
    }

    package func removeFromList(_ id: String) {
        guard items.contains(where: { $0.id == id && $0.state != .running }) else { return }
        if paused.removeValue(forKey: id) != nil { removePartial(id) }
        failures[id] = nil
        items.removeAll { $0.id == id }
        persist()
    }

    package func discardPrivateDownloads() {
        guard isPrivate, !discarded else { return }
        discarded = true
        let transfers = Array(active.values)
        active.removeAll()
        for transfer in transfers {
            transfer.download.delegate = nil
            transfer.download.cancel(nil)
        }
        paused.removeAll()
        resuming.removeAll()
        failures.removeAll()
        items.removeAll()
        try? FileManager.default.removeItem(at: fileRoot)
    }

    package func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let key = ObjectIdentifier(download)
        guard var transfer = active[key] else {
            completionHandler(nil)
            return
        }
        let name = Self.filename(suggestedFilename)
        let path = "\(transfer.id)/\(name)"
        guard let destination = fileURL(in: stagingRoot, id: transfer.id, path: path) else {
            fail(transfer.id, message: "Aven could not choose a safe destination.")
            _ = detach(download)
            persist()
            completionHandler(nil)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let verified = fileURL(in: stagingRoot, id: transfer.id, path: path),
                !FileManager.default.fileExists(atPath: verified.path)
            else { throw CocoaError(.fileWriteFileExists) }
            transfer.canRequestPause =
                (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes"
            active[key] = transfer
            update(transfer.id) {
                $0.name = name
                $0.path = path
                $0.mime = response.mimeType ?? ""
                $0.total = max(0, response.expectedContentLength)
            }
            persist()
            completionHandler(verified)
        } catch {
            _ = detach(download)
            fail(transfer.id, message: "Aven could not save this file.")
            persist()
            completionHandler(nil)
        }
    }

    package func downloadDidFinish(_ download: WKDownload) {
        guard let transfer = detach(download), var item = items.first(where: { $0.id == transfer.id }) else { return }
        do {
            guard let staged = fileURL(in: stagingRoot, id: item.id, path: item.path),
                let details = Self.fileDetails(staged)
            else { throw CocoaError(.fileReadNoSuchFile) }
            item.fileIdentity = details.identity
            item.received = details.size
            item.total = details.size
            update(item.id) { $0 = item }
            // Commit the staged file's identity before moving it into Files.
            guard persist() else { throw CocoaError(.fileWriteUnknown) }
            try finishSaving(item)
            update(item.id) {
                $0.state = .complete
                $0.paused = false
                $0.canResume = false
            }
        } catch {
            fail(transfer.id, message: "The completed file could not be saved. \(error.localizedDescription)")
        }
        persist()
    }

    private func finishSaving(_ item: DownloadRecord) throws {
        guard item.path == "\(item.id)/\(item.name)",
            let staged = fileURL(in: stagingRoot, id: item.id, path: item.path),
            let file = fileURL(in: fileRoot, id: item.id, path: item.path),
            let expected = item.fileIdentity, item.received == item.total
        else { throw CocoaError(.fileReadNoSuchFile) }
        if Self.matches(file, identity: expected, size: item.received) { return }
        guard Self.matches(staged, identity: expected, size: item.received) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let files = FileManager.default
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let verified = fileURL(in: fileRoot, id: item.id, path: item.path) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        // moveItem rejects an existing file, including a user file added through Files.
        try files.moveItem(at: staged, to: verified)
        _ = rmdir(staged.deletingLastPathComponent().path)
        guard Self.matches(verified, identity: expected, size: item.received) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private static func matches(_ file: URL, identity: String, size: Int64) -> Bool {
        guard let details = fileDetails(file) else { return false }
        return details.identity == identity && details.size == size
    }

    package func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let transfer = detach(download) else { return }
        if let resumeData, let view = download.webView {
            paused[transfer.id] = Resume(view: view, data: resumeData, canRequestPause: transfer.canRequestPause)
        } else {
            removePartial(transfer.id)
        }
        fail(transfer.id, message: error.localizedDescription)
        persist()
    }

    private func attach(_ download: WKDownload, to id: String, canRequestPause: Bool = false) {
        let key = ObjectIdentifier(download)
        let progress = download.progress.observe(\.fractionCompleted, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateProgress(key) }
        }
        active[key] = Transfer(download: download, id: id, progress: progress, canRequestPause: canRequestPause)
        download.delegate = self
    }

    private func updateProgress(_ key: ObjectIdentifier) {
        guard let transfer = active[key] else { return }
        update(transfer.id) {
            let progress = transfer.download.progress
            $0.received = max(0, progress.completedUnitCount)
            if progress.totalUnitCount > 0 { $0.total = progress.totalUnitCount }
        }
    }

    private func detach(_ download: WKDownload) -> Transfer? {
        let transfer = active.removeValue(forKey: ObjectIdentifier(download))
        transfer?.progress?.invalidate()
        download.delegate = nil
        return transfer
    }

    private func fail(_ id: String, message: String) {
        failures[id] = message
        update(id) {
            $0.state = .interrupted
            $0.paused = false
            $0.canResume = paused[id] != nil
        }
    }

    private func update(_ id: String, _ transform: (inout DownloadRecord) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items[index]
        transform(&next)
        if next != items[index] { items[index] = next }
    }

    private func removePartial(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        removePartial(item)
    }

    private func removePartial(_ item: DownloadRecord) {
        guard item.state != .complete, item.fileIdentity == nil, item.path == "\(item.id)/\(item.name)",
            let file = fileURL(in: stagingRoot, id: item.id, path: item.path),
            Self.identity(file) != nil
        else { return }
        try? FileManager.default.removeItem(at: file)
        _ = rmdir(file.deletingLastPathComponent().path)
    }

    private func loadCatalog() {
        guard !isPrivate, FileManager.default.fileExists(atPath: catalog.path) else { return }
        do {
            let saved = try JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: catalog))
            items = saved.map { savedItem in
                var item = savedItem
                if item.state == .running { item.state = .interrupted }
                if item.state == .interrupted, item.fileIdentity != nil {
                    do {
                        try finishSaving(item)
                        item.state = .complete
                    } catch {
                        failures[item.id] = "The completed file could not be recovered. \(error.localizedDescription)"
                    }
                } else if item.paused || item.canResume || item.state == .cancelled {
                    removePartial(item)
                }
                item.paused = false
                item.canResume = false
                item.source = URL(string: item.source).flatMap(Self.shareableSource)?.absoluteString ?? ""
                return item
            }
            if items != saved { persist() }
        } catch {
            canSave = false
            catalogError = "The downloads list couldn’t be opened. Existing files were kept."
        }
    }

    @discardableResult
    private func persist() -> Bool {
        if isPrivate { return true }
        guard canSave else { return false }
        do {
            try FileManager.default.createDirectory(
                at: catalog.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(
                to: catalog, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            catalogError = nil
            return true
        } catch {
            catalogError = "The downloads list couldn’t be saved. Existing files were kept."
            return false
        }
    }

    private func fileURL(in root: URL, id: String, path: String) -> URL? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard UUID(uuidString: id) != nil, parts.count == 2, String(parts[0]) == id,
            let filename = parts.last.map(String.init), filename == Self.filename(filename)
        else { return nil }
        let resolvedRoot = root.deletingLastPathComponent().resolvingSymlinksInPath()
            .appending(path: root.lastPathComponent).standardizedFileURL
        let file = resolvedRoot.appending(path: path).standardizedFileURL
        guard file.resolvingSymlinksInPath().standardizedFileURL == file else { return nil }
        return file
    }

    static func filename(_ suggested: String) -> String {
        let final = (suggested.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        guard !final.isEmpty, final != "/", final != ".", final != "..",
            final.rangeOfCharacter(from: .controlCharacters) == nil, final.utf8.count <= 255
        else { return "Download" }
        return final
    }

    static func identity(_ url: URL) -> String? {
        fileDetails(url)?.identity
    }

    private static func fileDetails(_ url: URL) -> (identity: String, size: Int64)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let device = attributes[.systemNumber] as? NSNumber,
            let inode = attributes[.systemFileNumber] as? NSNumber,
            let created = attributes[.creationDate] as? Date, let size = attributes[.size] as? NSNumber
        else { return nil }
        return ("\(device):\(inode):\(created.timeIntervalSince1970)", size.int64Value)
    }

    static func shareableSource(_ url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return NavigationInput.withoutCredentials(url)
    }
}

extension DownloadRecord {
    package var webKitType: UTType? {
        UTType(mimeType: mime) ?? UTType(filenameExtension: (name as NSString).pathExtension)
    }

    package var webKitKind: DownloadKind {
        let format = mime.lowercased()
        let type = webKitType
        if format.hasPrefix("image/") || type?.conforms(to: .image) == true { return .image }
        if format.hasPrefix("video/") || type?.conforms(to: .video) == true || type?.conforms(to: .movie) == true {
            return .video
        }
        if format.hasPrefix("audio/") || type?.conforms(to: .audio) == true { return .audio }
        if type?.conforms(to: .archive) == true { return .archive }
        if format.hasPrefix("text/") || type?.conforms(to: .content) == true { return .document }
        return .other
    }
}
