import Combine
import Foundation
import WebKit

@MainActor
package final class WebKitDownloads: NSObject, ObservableObject, WKDownloadDelegate {
    package struct Item: Identifiable {
        package let id: UUID
        package var name: String
        package var state: State
    }

    package enum State {
        case transferring, complete(URL), failed(String), cancelled
    }

    @Published package private(set) var items: [Item] = []
    private var active: [ObjectIdentifier: (download: WKDownload, id: UUID, destination: URL?)] = [:]
    private let root: URL
    private let isPrivate: Bool

    init(isPrivate: Bool) {
        self.isPrivate = isPrivate
        let files = FileManager.default
        root =
            (isPrivate ? files.temporaryDirectory : files.urls(for: .documentDirectory, in: .userDomainMask)[0])
            .appendingPathComponent(isPrivate ? "Aven Private \(UUID().uuidString)" : "Downloads", isDirectory: true)
        super.init()
    }

    func add(_ download: WKDownload) {
        let id = UUID()
        active[ObjectIdentifier(download)] = (download, id, nil)
        items.insert(Item(id: id, name: "Download", state: .transferring), at: 0)
        download.delegate = self
    }

    package func cancel(_ id: UUID) {
        guard let entry = active.values.first(where: { $0.id == id }) else { return }
        finish(entry.download, with: .cancelled, removeFile: true)
        entry.download.cancel { _ in }
    }

    package func discardPrivateDownloads() {
        guard isPrivate else { return }
        for id in active.values.map(\.id) { cancel(id) }
        try? FileManager.default.removeItem(at: root)
        items.removeAll()
    }

    package func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let key = ObjectIdentifier(download)
        guard var entry = active[key], let index = items.firstIndex(where: { $0.id == entry.id }) else {
            completionHandler(nil)
            return
        }
        let directory = root.appendingPathComponent(entry.id.uuidString, isDirectory: true)
        let filename = (suggestedFilename.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        let name = filename.isEmpty || [".", "..", "/"].contains(filename) ? "Download" : filename
        items[index].name = name
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(name)
            entry.destination = url
            active[key] = entry
            completionHandler(url)
        } catch {
            finish(download, with: .failed(error.localizedDescription), removeFile: true)
            completionHandler(nil)
        }
    }

    package func downloadDidFinish(_ download: WKDownload) {
        guard let destination = active[ObjectIdentifier(download)]?.destination else { return }
        finish(download, with: .complete(destination), removeFile: false)
    }

    package func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        finish(download, with: .failed(error.localizedDescription), removeFile: true)
    }

    private func finish(_ download: WKDownload, with state: State, removeFile: Bool) {
        guard let entry = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if removeFile, let file = entry.destination {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        if let index = items.firstIndex(where: { $0.id == entry.id }) { items[index].state = state }
    }
}
