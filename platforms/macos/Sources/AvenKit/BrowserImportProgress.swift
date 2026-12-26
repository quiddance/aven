import AvenCore

public typealias BrowserImportProgress = AvenCore.BrowserImportProgress
public typealias BrowserImportObserver = @MainActor (BrowserImportProgress.Event) -> Void

extension BrowserImportProgress {
    public init(source: LocalBrowserImport?, categories: [LocalBrowserImport.Category], extensions: Set<String>) {
        let work: [(BrowserImportCategory, Int)] = (source.map { _ in categories } ?? []).compactMap { category in
            let count: Int
            if category == .spaces {
                count = 1
            } else if category == .bookmarks, let chrome = source?.chrome, chrome.isChrome {
                // Include rejected files when another profile makes Bookmarks selectable.
                count = chrome.profiles.filter { $0.chromeBookmarks != nil }.count
            } else if let chromium = source?.arc ?? source?.chrome {
                count =
                    category == .extensions
                    ? chromium.profiles.reduce(0) { count, profile in
                        count + profile.extensions.filter { extensions.contains("\(profile.id)/\($0.id)") }.count
                    }
                    : chromium.profiles.filter { !($0.files[category] ?? []).isEmpty }.count
            } else if let zen = source?.zen {
                count = zen.profiles.filter { $0.files[category] != nil }.count
            } else {
                count = 1
            }
            return count > 0 ? (category, count) : nil
        }
        self.init(work: work, setup: source == nil)
    }

}
