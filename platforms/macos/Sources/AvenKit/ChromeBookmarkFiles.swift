import AvenCore
import Foundation

/// Keep the discovered file set fixed through review. Never look for new siblings at apply time.
struct ChromeBookmarkFiles: Sendable {
    private var urls = [ChromeBookmarkStore: URL]()
    private var unavailable = Set<ChromeBookmarkStore>()

    init?(directory: URL, scan: BrowserImportScan) {
        for store in ChromeBookmarkStore.allCases {
            let probe = BrowserImportScan()
            if let url = probe.file(
                in: directory, named: store.rawValue, limit: BookmarkImport.maximumFileSize, reportEmpty: true
            ) {
                urls[store] = url
            } else if !probe.issues.isEmpty {
                unavailable.insert(store)
                scan.issues.formUnion(probe.issues)
            }
        }
        if urls.isEmpty && unavailable.isEmpty { return nil }
    }

    var files: [URL] { ChromeBookmarkStore.allCases.compactMap { urls[$0] } }

    func read() -> ChromeBookmarks {
        ChromeBookmarks { store in
            if unavailable.contains(store) { throw WorkspaceMigrationError.unreadableFile }
            guard let url = urls[store] else { return nil }
            return try LocalBrowserImport.read(url, limit: BookmarkImport.maximumFileSize)
        }
    }
}
