import Foundation

public enum WorkspaceMigrationError: LocalizedError {
    case unreadableFile, oversizedFile, invalidBookmarks, invalidSafariBookmarks, invalidBackup, unavailableWorkspace

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: "Choose a readable file."
        case .oversizedFile: "This file exceeds Aven’s import size limit."
        case .invalidBookmarks: "Choose a bookmark HTML export or a Markdown file containing links."
        case .invalidSafariBookmarks:
            "This ZIP file couldn’t be read as a Safari bookmark export. Choose an export with Bookmarks selected, or select the bookmark HTML file."
        case .invalidBackup: "This file is not a valid Aven workspace backup."
        case .unavailableWorkspace: "The destination workspace is unavailable."
        }
    }
}

package protocol BookmarkHTMLNode {
    var bookmarkName: String? { get }
    var bookmarkText: String { get }
    var bookmarkHref: String { get }
    var bookmarkChildren: [Self] { get }
}

public struct BookmarkImport: Sendable {
    private struct Entry: Sendable {
        let url: URL
        let key: String
        let title: String
        let path: [String]
    }

    public struct Summary: Equatable, Sendable {
        public fileprivate(set) var pins = 0
        public fileprivate(set) var folders = 0
        public fileprivate(set) var reusedFolders = 0
        public fileprivate(set) var duplicates = 0
        public fileprivate(set) var skipped = 0
        public fileprivate(set) var hasNestedFolders = false
        public fileprivate(set) var sampleTitles = [String]()

        package var duplicateDetail: String? {
            guard duplicates > 0 else { return nil }
            return duplicates == 1 ? "1 duplicate" : "\(duplicates) duplicates"
        }
    }

    private let entries: [Entry]
    private let skipped: Int
    package static let maximumFileSize = 16 * 1024 * 1024

    package init<Element: BookmarkHTMLNode>(html: Data, root: (String) throws -> Element) throws {
        let source = try Self.text(html)
        try self.init { try Self.readHTML(source, root: root, collect: $0) }
    }

    package init(markdown: Data, links: (String) throws -> [(URL, String)]) throws {
        let source = try Self.text(markdown)
        try self.init { try Self.readMarkdown(source, links: links, collect: $0) }
    }

    private static func text(_ data: Data) throws -> String {
        guard data.count <= maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        guard let decoded = String(data: data, encoding: .utf8), !decoded.contains("\0") else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        return String(decoded.drop(while: { $0 == "\u{FEFF}" }))
    }

    package init(
        allowEmpty: Bool = false,
        readEntries: ((_ address: String, _ title: String, _ path: [String]) throws -> Void) throws -> Void
    )
        throws
    {
        var entries = [Entry]()
        var skipped = 0
        func collect(_ address: String, title: String, path: [String]) throws {
            guard entries.count + skipped < 20_000 else { throw WorkspaceMigrationError.oversizedFile }
            let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.utf8.contains(0), !path.contains(where: { $0.utf8.contains(0) }),
                !address.utf8.contains(0), address.utf8.count <= 8192, let url = URL(string: address),
                let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                parts.host?.isEmpty == false, parts.user == nil, parts.password == nil
            else { skipped += 1; return }
            let name = Self.label(title)
            let folder = path.joined(separator: " › ")
            guard folder.utf8.count <= 4096, path.count <= FolderTree.maximumLevels else {
                throw WorkspaceMigrationError.oversizedFile
            }
            entries.append(
                Entry(
                    url: url, key: Self.urlKey(url), title: name.isEmpty ? url.host ?? address : name,
                    path: path.filter { !$0.isEmpty }))
        }
        try readEntries(collect)
        guard allowEmpty || !entries.isEmpty || skipped > 0 else { throw WorkspaceMigrationError.invalidBookmarks }
        self.entries = entries
        self.skipped = skipped
    }

    init(combining trees: [BookmarkImport]) {
        entries = trees.flatMap(\.entries)
        skipped = trees.reduce(0) { $0 + $1.skipped }
    }

    var hasPins: Bool { !entries.isEmpty }

    package var emptySummary: Summary? {
        hasPins ? nil : Summary(skipped: skipped)
    }

    public func preview(in space: AvenSpace) -> Summary {
        plan(for: space).summary
    }

    private struct Placement: Hashable {
        let folder: UUID?
        let address: String
    }

    private struct FolderKey: Hashable {
        let parent: UUID?
        let name: String
    }

    private func plan(for space: AvenSpace) -> (tabs: [AvenTab], folders: [AvenFolder], summary: Summary) {
        var summary = Summary()
        summary.skipped = skipped
        var pinned = Set(
            space.tabs.filter(\.pinned).map {
                Placement(folder: $0.folderID, address: Self.urlKey($0.pinnedURL ?? $0.url))
            })
        let existing = space.folders.filter { $0.live == nil }
        var ids = Dictionary(
            existing.map { (FolderKey(parent: $0.parentID, name: $0.name), $0.id) },
            uniquingKeysWith: { first, _ in first })
        var reused = Set<UUID>()
        var created = Set<UUID>()
        var folders = [AvenFolder]()
        var tabs = [AvenTab]()
        for entry in entries {
            var existingPath = [UUID]()
            var parent: UUID?
            for name in entry.path {
                let key = FolderKey(parent: parent, name: name)
                if let id = ids[key] {
                    if !created.contains(id) { existingPath.append(id) }
                    parent = id
                } else {
                    var folder = AvenFolder(name: name)
                    folder.parentID = parent
                    folder.collapsed = true
                    ids[key] = folder.id
                    created.insert(folder.id)
                    folders.append(folder)
                    parent = folder.id
                }
            }
            // A new folder cannot contain an existing placement. Resolve the entire
            // path before comparing pins, including those from an earlier store.
            guard pinned.insert(Placement(folder: parent, address: entry.key)).inserted else {
                summary.duplicates += 1
                continue
            }
            reused.formUnion(existingPath)
            var tab = AvenTab(url: entry.url, title: entry.title, pinned: true)
            tab.folderID = parent
            tabs.append(tab)
            summary.hasNestedFolders = summary.hasNestedFolders || entry.path.count > 1
        }
        summary.folders = folders.count
        summary.reusedFolders = reused.count
        summary.pins = tabs.count
        summary.sampleTitles = tabs.prefix(4).map(\.title)
        return (tabs, folders, summary)
    }

    package func addPins(to space: inout AvenSpace) -> Summary {
        let additions = plan(for: space)
        space.folders += additions.folders
        space.tabs += additions.tabs
        return additions.summary
    }

    // A portable list has no reliable close times or profile identities.
    // Flatten in export order, keeping the first label for a repeated URL.
    func archivePlan() -> (tabs: [AvenTab], duplicates: Int, skipped: Int, excess: Int) {
        var seen = Set<String>(), tabs = [AvenTab]()
        var duplicates = 0, skipped = self.skipped, excess = 0
        for entry in entries {
            guard CollectionDocument.allowed(entry.url.absoluteString), !entry.title.utf8.contains(0)
            else { skipped += 1; continue }
            guard seen.insert(entry.key).inserted else { duplicates += 1; continue }
            guard tabs.count < 500 else { excess += 1; continue }
            tabs.append(AvenTab(url: entry.url, title: entry.title))
        }
        return (tabs, duplicates, skipped, excess)
    }

    private static func urlKey(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        if parts.port == (parts.scheme == "https" ? 443 : 80) { parts.port = nil }
        return parts.string ?? url.absoluteString
    }

    private static func label(_ title: String) -> String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
    }

    private static func readHTML<Element: BookmarkHTMLNode>(
        _ source: String, root parse: (String) throws -> Element, collect: (String, String, [String]) throws -> Void
    ) throws {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = "<!DOCTYPE NETSCAPE-Bookmark-file-1>"
        guard String(text.prefix(header.count)).caseInsensitiveCompare(header) == .orderedSame else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        let body = String(text.dropFirst(header.count))
        guard body.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
            body.range(of: "<!ENTITY", options: .caseInsensitive) == nil
        else { throw WorkspaceMigrationError.invalidBookmarks }

        let root = try parse(body)

        func visit(
            _ element: Element, path: [String], pendingFolder: inout String?, inList: Bool, depth: Int
        ) throws {
            guard depth < 128 else { throw WorkspaceMigrationError.oversizedFile }
            switch element.bookmarkName?.lowercased() {
            case "head", "script", "style", "template":
                return
            case "dl":
                let folder = pendingFolder
                pendingFolder = nil
                var nextFolder: String?
                let nextPath = path + (folder.map { [$0] } ?? [])
                for child in element.bookmarkChildren {
                    try visit(child, path: nextPath, pendingFolder: &nextFolder, inList: true, depth: depth + 1)
                }
            case "h3" where inList:
                let name = label(element.bookmarkText)
                pendingFolder = name.isEmpty ? nil : name
            case "a" where inList:
                let address = element.bookmarkHref
                try collect(address, element.bookmarkText, path)
                pendingFolder = nil
            default:
                for child in element.bookmarkChildren {
                    try visit(child, path: path, pendingFolder: &pendingFolder, inList: inList, depth: depth + 1)
                }
            }
        }
        var folder: String?
        try visit(root, path: [], pendingFolder: &folder, inList: false, depth: 0)
    }

    private static func readMarkdown(
        _ source: String, links: (String) throws -> [(URL, String)], collect: (String, String, [String]) throws -> Void
    ) throws {
        var headings = [(level: Int, title: String)]()
        var fence: String?
        for raw in source.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let activeFence = fence {
                if line.hasPrefix(activeFence) { fence = nil }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(3))
                continue
            }
            let marker = line.prefix(while: { $0 == "#" })
            if (1...6).contains(marker.count), line.dropFirst(marker.count).first?.isWhitespace == true {
                let title = label(String(line.dropFirst(marker.count)))
                headings.removeAll { $0.level >= marker.count }
                if !title.isEmpty && title.caseInsensitiveCompare("Arc Data Export") != .orderedSame {
                    headings.append((marker.count, title))
                }
                continue
            }
            let bareLink = ["- ", "* ", "+ "].contains(String(line.prefix(2))) ? String(line.dropFirst(2)) : line
            guard line.contains("](") || line.contains("<") || bareLink.hasPrefix("http") else { continue }
            guard line.utf8.count <= 32_768 else { throw WorkspaceMigrationError.oversizedFile }
            let path = headings.map(\.title)
            let extracted = try links(line)
            for (url, title) in extracted { try collect(url.absoluteString, title, path) }
            if extracted.isEmpty && (bareLink.hasPrefix("https://") || bareLink.hasPrefix("http://")),
                !bareLink.contains(where: \.isWhitespace)
            {
                try collect(bareLink, "", path)
            }
        }
    }
}
