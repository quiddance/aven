import Darwin
import Foundation

public struct LocalBrowserImport: Sendable {
    public enum Source: String, Sendable {
        case arc = "Arc"
        case chrome = "Chrome"
        case firefox = "Firefox"
        case zen = "Zen"
        case safari = "Safari"
    }

    public enum Category: String, CaseIterable, Sendable {
        case bookmarks = "Bookmarks"
        case history = "History"
        case cookies = "Cookies"
    }

    public enum Contents: Sendable {
        case bookmarks(BookmarkImport)
        case history(BrowserHistoryImport)
        case cookies(BrowserCookieImport)
    }

    private static let bookmarksLimit = 16 * 1024 * 1024
    private static let databaseLimit = 512 * 1024 * 1024
    private let source: Source
    private let files: [Category: URL]

    public var categories: [Category] { Category.allCases.filter { files[$0] != nil } }

    public init(source: Source, includeProfileData: Bool) {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        self.init(source: source, library: library, includeProfileData: includeProfileData)
    }

    init(source: Source, library: URL, includeProfileData: Bool) {
        self.source = source
        let library = library.resolvingSymlinksInPath()
        let support = library.appendingPathComponent("Application Support")
        var files = [Category: URL]()
        switch source {
        case .chrome, .arc:
            let root = support.appendingPathComponent(source == .chrome ? "Google/Chrome" : "Arc/User Data")
            let profile = Self.chromiumProfile(root)
            files[.bookmarks] = Self.file(in: profile, named: "Bookmarks", limit: Self.bookmarksLimit)
            if includeProfileData {
                files[.history] = Self.file(in: profile, named: "History", limit: Self.databaseLimit)
            }
        case .firefox, .zen:
            let root = support.appendingPathComponent(source == .firefox ? "Firefox" : "zen")
            if let profile = Self.geckoProfile(root) {
                let places = Self.file(in: profile, named: "places.sqlite", limit: Self.databaseLimit)
                files[.bookmarks] = places
                if includeProfileData {
                    files[.history] = places
                    files[.cookies] = Self.file(in: profile, named: "cookies.sqlite", limit: Self.databaseLimit)
                }
            }
        case .safari:
            files[.bookmarks] = Self.file(
                in: library.appendingPathComponent("Safari"), named: "Bookmarks.plist", limit: Self.bookmarksLimit)
        }
        self.files = files
    }

    public func read(_ category: Category) throws -> Contents {
        guard let url = files[category], Self.isRegularSource(url, limit: Self.databaseLimit) else {
            throw ProfileDataImportError.invalidFile
        }
        switch category {
        case .bookmarks: return .bookmarks(try bookmarks(url))
        case .history: return .history(try BrowserHistoryImport(file: url, live: true))
        case .cookies: return .cookies(try BrowserCookieImport(file: url, live: true))
        }
    }

    private static func file(in folder: URL, named name: String, limit: Int) -> URL? {
        let url = folder.appendingPathComponent(name)
        return isRegularSource(url, limit: limit) ? url : nil
    }

    private static func isRegularSource(_ url: URL, limit: Int) -> Bool {
        guard url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            info.isRegularFile == true, let size = info.fileSize, (1...limit).contains(size)
        else { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        guard isRegularSource(url, limit: limit) else { throw ProfileDataImportError.invalidFile }
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw ProfileDataImportError.invalidFile }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw ProfileDataImportError.invalidFile
        }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw WorkspaceMigrationError.oversizedFile }
        return data
    }

    private static func chromiumProfile(_ root: URL) -> URL {
        let state = root.appendingPathComponent("Local State")
        if let data = try? read(state, limit: 8 * 1024 * 1024),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let profile = json["profile"] as? [String: Any],
            let name = profile["last_used"] as? String,
            name == "Default" || (name.hasPrefix("Profile ") && Int(name.dropFirst(8)) != nil)
        {
            return root.appendingPathComponent(name)
        }
        return root.appendingPathComponent("Default")
    }

    private static func geckoProfile(_ root: URL) -> URL? {
        let profileDirectory = root.appendingPathComponent("Profiles")
        if let data = try? read(root.appendingPathComponent("profiles.ini"), limit: 256 * 1024),
            let text = String(data: data, encoding: .utf8)
        {
            var section = ""
            var sections = [String: [String: String]]()
            for line in text.split(whereSeparator: \.isNewline) {
                if line.first == "[", line.last == "]" {
                    section = String(line.dropFirst().dropLast())
                } else {
                    let pair = line.split(separator: "=", maxSplits: 1)
                    if pair.count == 2 { sections[section, default: [:]][String(pair[0])] = String(pair[1]) }
                }
            }
            let installs = Set(sections.filter { $0.key.hasPrefix("Install") }.values.compactMap { $0["Default"] })
            let defaults = Set(
                sections.filter {
                    $0.key.hasPrefix("Profile") && $0.value["IsRelative"] == "1" && $0.value["Default"] == "1"
                }.values.compactMap { $0["Path"] })
            let path = installs.count == 1 ? installs.first : (defaults.count == 1 ? defaults.first : nil)
            if let path, path.hasPrefix("Profiles/") {
                let name = String(path.dropFirst(9))
                if !name.isEmpty, name != ".", name != "..", !name.contains("/") {
                    return profileDirectory.appendingPathComponent(name)
                }
            }
            if !installs.isEmpty || !defaults.isEmpty { return nil }
        }
        // A lone standard profile is unambiguous even if Gecko has not recorded a default.
        guard profileDirectory.resolvingSymlinksInPath().path == profileDirectory.standardizedFileURL.path else {
            return nil
        }
        let profiles =
            (try? FileManager.default.contentsOfDirectory(
                at: profileDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        let candidates = profiles.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        return candidates.count == 1 ? candidates.first : nil
    }

    private func bookmarks(_ file: URL) throws -> BookmarkImport {
        switch source {
        case .chrome, .arc:
            let data = try Self.read(file, limit: Self.bookmarksLimit)
            let document = try JSONDecoder().decode(ChromiumBookmarks.self, from: data)
            return try BookmarkImport { collect in
                func visit(_ node: ChromiumBookmarks.Node, path: [String]) throws {
                    guard path.count < 32 else { throw WorkspaceMigrationError.invalidBookmarks }
                    if node.type == "url", let url = node.url {
                        try collect(url, node.name, path)
                    } else if node.type == "folder" {
                        for child in node.children ?? [] { try visit(child, path: path + [node.name]) }
                    }
                }
                for root in [document.roots.bookmarkBar, document.roots.other, document.roots.synced].compactMap({ $0 })
                {
                    try visit(root, path: [])
                }
            }
        case .safari:
            let data = try Self.read(file, limit: Self.bookmarksLimit)
            guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { throw WorkspaceMigrationError.invalidBookmarks }
            return try BookmarkImport { collect in
                func visit(_ node: [String: Any], path: [String], depth: Int) throws {
                    guard depth < 32 else { throw WorkspaceMigrationError.invalidBookmarks }
                    if let url = node["URLString"] as? String {
                        let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                        try collect(url, title, path)
                    } else if let children = node["Children"] as? [[String: Any]] {
                        let folder = node["Title"] as? String
                        let next = folder.map { path + [$0] } ?? path
                        for child in children { try visit(child, path: next, depth: depth + 1) }
                    }
                }
                try visit(root, path: [], depth: 0)
            }
        case .firefox, .zen:
            return try Self.geckoBookmarks(file)
        }
    }

    private struct ChromiumBookmarks: Decodable {
        struct Roots: Decodable {
            let bookmarkBar: Node?
            let other: Node?
            let synced: Node?

            private enum CodingKeys: String, CodingKey {
                case bookmarkBar = "bookmark_bar"
                case other, synced
            }
        }

        struct Node: Decodable {
            let type: String
            let name: String
            let url: String?
            let children: [Node]?
        }
        let roots: Roots
    }

    private struct GeckoBookmark {
        let id: Int64
        let title: String
        let url: String?
    }

    private static func geckoBookmarks(_ file: URL) throws -> BookmarkImport {
        let database = try ImportDatabase(file, live: true)
        var children = [Int64: [GeckoBookmark]]()
        var roots = [GeckoBookmark]()
        var count = 0
        try database.read(
            """
            SELECT b.id, b.parent, b.guid, b.title, p.url FROM moz_bookmarks b
            LEFT JOIN moz_places p ON b.type = 1 AND p.id = b.fk
            WHERE b.type IN (1, 2)
            ORDER BY b.parent, b.position LIMIT 20001
            """
        ) { row in
            count += 1
            guard count <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
            let item = GeckoBookmark(id: row.integer(0), title: row.text(3) ?? "", url: row.text(4))
            if let guid = row.text(2), ["toolbar_____", "menu________", "unfiled_____", "mobile______"].contains(guid) {
                roots.append(item)
            }
            children[row.integer(1), default: []].append(item)
        }
        return try BookmarkImport { collect in
            var visited = Set<Int64>()
            func visit(_ item: GeckoBookmark, path: [String]) throws {
                guard path.count < 32, visited.insert(item.id).inserted else { return }
                if let url = item.url {
                    try collect(url, item.title, path)
                } else {
                    for child in children[item.id] ?? [] { try visit(child, path: path + [item.title]) }
                }
            }
            for root in roots { try visit(root, path: []) }
        }
    }
}
