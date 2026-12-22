import AvenCore
import Darwin
import Foundation

public struct LocalBrowserImport: Sendable {
    public enum Source: String, CaseIterable, Sendable {
        case arc = "Arc"
        case dia = "Dia"
        case chrome = "Chrome"
        case opera = "Opera"
        case vivaldi = "Vivaldi"
        case brave = "Brave"
        case firefox = "Firefox"
        case zen = "Zen"
        case safari = "Safari"
    }

    public typealias Category = AvenCore.BrowserImportCategory

    public enum Contents: Sendable {
        case bookmarks(BookmarkImport)
        case history(BrowserHistoryImport)
        case cookies(BrowserCookieImport)
    }

    private static let bookmarksLimit = 16 * 1024 * 1024
    private static let databaseLimit = 512 * 1024 * 1024
    private let folderAccess: BrowserImportFolder?
    package var usesSelectedFolder: Bool { folderAccess != nil }
    private let source: Source
    private let files: [Category: URL]
    private let issues: Set<BrowserImportIssue>
    package var discoveryIssue: BrowserImportIssue? {
        BrowserImportIssue.resolve(issues, hasData: !categories.isEmpty)
    }

    public let arc: ArcBrowserImport?
    public let zen: ZenBrowserImport?
    public let chrome: ArcBrowserImport?
    public var name: String { source.rawValue }
    public var credentialKeychainService: String? {
        (arc ?? chrome)?.keychainService
    }

    public var categories: [Category] {
        arc?.categories ?? chrome?.categories ?? zen?.categories ?? Category.allCases.filter { files[$0] != nil }
    }
    public var defaultCategories: [Category] {
        categories.filter(\.selectedByDefault)
    }

    static var library: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
    }

    package static var requiresFolderSelection: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    public init(source: Source, includeProfileData: Bool, diaExport: URL? = nil) {
        self.init(source: source, library: Self.library, includeProfileData: includeProfileData, diaExport: diaExport)
    }

    package static func discover(
        source: Source, includeProfileData: Bool, diaExport: URL?, selectedFolder: URL?,
        requiresSelection: Bool, library: URL? = nil
    ) -> Self? {
        let library = library ?? Self.library
        let access = selectedFolder.flatMap { BrowserImportFolder($0, source: source, library: library) }
        // An invalid selection must never fall back to an automatic scan, even on older systems.
        let plan = BrowserImportRead.plan(
            requiresSelection: requiresSelection || selectedFolder != nil, hasSelection: access != nil,
            hasExport: source == .dia && diaExport != nil)
        guard plan != .awaitFolder else { return nil }
        return Self(
            source: source, library: library, includeProfileData: includeProfileData, diaExport: diaExport,
            folderAccess: access, exportOnly: plan == .exportOnly)
    }

    init(
        source: Source, library: URL, includeProfileData: Bool, diaExport: URL? = nil,
        folderAccess: BrowserImportFolder? = nil, exportOnly: Bool = false
    ) {
        self.folderAccess = folderAccess
        self.source = source
        let library = library.resolvingSymlinksInPath()
        let scan = BrowserImportScan()
        let root: URL?
        if exportOnly {
            root = nil
        } else if let folderAccess {
            root = folderAccess.root
            scan.issues.formUnion(folderAccess.issues)
        } else {
            root = scan.directory(in: library, named: source.dataFolderPath)
        }
        if !exportOnly, root == nil { scan.issues.insert(.missingFolder) }
        let layout = folderAccess?.layout ?? (source == .arc ? .container : .data)
        var files = [Category: URL]()
        var arc: ArcBrowserImport?
        var zen: ZenBrowserImport?
        var chrome: ArcBrowserImport?
        switch source {
        case .arc, .chrome, .opera, .vivaldi, .brave, .dia:
            let imported = ArcBrowserImport(
                root: root, folderLayout: layout, includeProfileData: includeProfileData, source: source,
                diaExport: diaExport, scan: scan)
            if source == .arc { arc = imported } else { chrome = imported }
        case .zen:
            zen = ZenBrowserImport(root: root, layout: layout, includeProfileData: includeProfileData, scan: scan)
        case .firefox:
            guard let root else { break }
            if let profile = Self.geckoProfile(root, layout: layout, scan: scan) {
                let places = scan.file(in: profile, named: "places.sqlite", limit: Self.databaseLimit)
                files[.bookmarks] = places
                if includeProfileData {
                    files[.history] = places
                    files[.cookies] = scan.file(in: profile, named: "cookies.sqlite", limit: Self.databaseLimit)
                }
            } else {
                scan.issues.insert(.unsupportedLayout)
            }
        case .safari:
            guard let root else { break }
            files[.bookmarks] = scan.file(in: root, named: "Bookmarks.plist", limit: Self.bookmarksLimit)
        }
        self.issues = scan.issues
        self.files = files
        self.arc = arc
        self.zen = zen
        self.chrome = chrome
    }

    public func read(_ category: Category) throws -> Contents {
        guard let url = files[category], Self.isRegularSource(url, limit: Self.databaseLimit) else {
            throw ProfileDataImportError.invalidFile
        }
        switch category {
        case .spaces, .passwords, .extensions: throw ProfileDataImportError.unsupportedFormat
        case .bookmarks: return .bookmarks(try bookmarks(url))
        case .history: return .history(try BrowserHistoryImport(file: url, live: true))
        case .cookies: return .cookies(try BrowserCookieImport(file: url, live: true))
        }
    }

    static func file(in folder: URL, named name: String, limit: Int) -> URL? {
        BrowserImportScan().file(in: folder, named: name, limit: limit)
    }

    private static func isRegularSource(_ url: URL, limit: Int) -> Bool {
        guard url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            info.isRegularFile == true, let size = info.fileSize, (1...limit).contains(size)
        else { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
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

    private static func geckoProfile(_ root: URL, layout: BrowserFolderLayout, scan: BrowserImportScan) -> URL? {
        if layout == .profile { return root }
        guard let profileDirectory = layout == .profiles ? root : scan.directory(in: root, named: "Profiles")
        else { return nil }
        let data = layout == .profiles ? nil : scan.read(in: root, named: "profiles.ini", limit: 256 * 1024)
        switch BrowserProfileSelection.gecko(data) {
        case .named(let name): return scan.directory(in: profileDirectory, named: name)
        case .ambiguous: return nil
        case .fallback: break
        }
        // A lone standard profile is unambiguous even if Gecko has not recorded a default.
        guard scan.issues.isEmpty else { return nil }
        let candidates = scan.subdirectories(in: profileDirectory)
        guard candidates.count == 1, scan.issues.isSubset(of: [.linked]) else { return nil }
        return candidates.first
    }

    private func bookmarks(_ file: URL) throws -> BookmarkImport {
        switch source {
        case .chrome, .arc, .dia, .opera, .vivaldi, .brave:
            let data = try Self.read(file, limit: Self.bookmarksLimit)
            return try BookmarkImport.chromium(data, opera: source == .opera)
        case .safari:
            let data = try Self.read(file, limit: Self.bookmarksLimit)
            return try BookmarkImport.safari(data)
        case .firefox, .zen:
            return try Self.geckoBookmarks(file)
        }
    }

    static func geckoBookmarks(_ file: URL) throws -> BookmarkImport {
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
