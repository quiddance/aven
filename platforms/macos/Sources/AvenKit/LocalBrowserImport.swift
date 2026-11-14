import AvenCore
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
        let data = try? read(root.appendingPathComponent("Local State"), limit: 8 * 1024 * 1024)
        return root.appendingPathComponent(BrowserProfileSelection.chromium(data))
    }

    private static func geckoProfile(_ root: URL) -> URL? {
        let profileDirectory = root.appendingPathComponent("Profiles")
        let data = try? read(root.appendingPathComponent("profiles.ini"), limit: 256 * 1024)
        switch BrowserProfileSelection.gecko(data) {
        case .named(let name): return profileDirectory.appendingPathComponent(name)
        case .ambiguous: return nil
        case .fallback: break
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
            return try BookmarkImport.chromium(data)
        case .safari:
            let data = try Self.read(file, limit: Self.bookmarksLimit)
            return try BookmarkImport.safari(data)
        case .firefox, .zen:
            return try Self.geckoBookmarks(file)
        }
    }

    private static func geckoBookmarks(_ file: URL) throws -> BookmarkImport {
        let database = try ImportDatabase(file, live: true)
        var bookmarks = [BookmarkImport.GeckoBookmark]()
        try database.read(
            """
            SELECT b.id, b.parent, b.guid, b.title, p.url FROM moz_bookmarks b
            LEFT JOIN moz_places p ON b.type = 1 AND p.id = b.fk
            WHERE b.type IN (1, 2)
            ORDER BY b.parent, b.position LIMIT 20001
            """
        ) { row in
            guard bookmarks.count < 20_000 else { throw WorkspaceMigrationError.oversizedFile }
            bookmarks.append(
                .init(
                    id: row.integer(0), parent: row.integer(1), title: row.text(3) ?? "", url: row.text(4),
                    guid: row.text(2)))
        }
        return try BookmarkImport.gecko(bookmarks)
    }
}
