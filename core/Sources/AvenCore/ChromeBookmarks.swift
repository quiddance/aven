import Foundation

/// Both files belong to one selected profile. A missing store is normal.
package enum ChromeBookmarkStore: String, CaseIterable, Sendable {
    case local = "Bookmarks"
    case account = "AccountBookmarks"

    package var title: String {
        self == .local ? "Local bookmarks" : "Account bookmarks"
    }

    package var previewWarning: String {
        let file = self == .local ? "local" : "account"
        return
            "Bookmarks couldn’t be previewed from the \(file) file. Try a Chrome HTML export in More Options → Import from Files."
    }

    package var failure: BrowserImportReport.Row {
        .init(
            .bookmarks, .failed("Aven couldn’t read this file. Try a bookmark HTML export from Chrome."), title: title)
    }
}

package struct ChromeBookmarks: Sendable {
    package let bookmarks: BookmarkImport?
    package let included: Set<ChromeBookmarkStore>
    package let failures: [ChromeBookmarkStore]

    package var hasPins: Bool { bookmarks?.hasPins == true }

    package var importedTitle: String? {
        failures.isEmpty ? nil : included.first?.title
    }

    package var emptyRow: BrowserImportReport.Row? {
        guard let bookmarks, !hasPins else { return nil }
        let summary = bookmarks.preview(in: AvenSpace(name: "Preview", profileID: UUID()))
        return .init(.bookmarks, .imported(0, skipped: summary.skipped), title: importedTitle)
    }

    /// Read stores independently. A corrupt tree must not discard a valid sibling.
    /// Combine before planning to count shared folders and duplicate links just once.
    package init(read: (ChromeBookmarkStore) throws -> Data?) {
        var accepted = Set<ChromeBookmarkStore>()
        var trees = [BookmarkImport]()
        var failed = [ChromeBookmarkStore]()
        for store in ChromeBookmarkStore.allCases {
            do {
                guard let data = try read(store) else { continue }
                guard data.count <= BookmarkImport.maximumFileSize else {
                    throw WorkspaceMigrationError.oversizedFile
                }
                trees.append(try .chromium(data, chrome: true))
                accepted.insert(store)
            } catch {
                failed.append(store)
            }
        }
        bookmarks = trees.isEmpty ? nil : BookmarkImport(combining: trees)
        included = accepted
        failures = failed
    }
}
