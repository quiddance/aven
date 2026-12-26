import AvenCore
import CSQLite
import CoreGraphics
import ImageIO
import XCTest

@testable import AvenKit

final class BrowserFaviconImportTests: XCTestCase {
    func testInstalledBrowserCachesReadOnlyWhenExplicitlyEnabled() throws {
        guard let output = ProcessInfo.processInfo.environment["AVEN_INSTALLED_ICON_CHECK"] else {
            throw XCTSkip("Set AVEN_INSTALLED_ICON_CHECK for an authorized count-only local cache check")
        }
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let export = ProcessInfo.processInfo.environment["AVEN_DIA_EXPORT"].map { URL(fileURLWithPath: $0) }
        var counts = [[String: Int]]()
        for kind in [LocalBrowserImport.Source.arc, .dia, .zen] {
            let source = LocalBrowserImport(
                source: kind, library: library, includeProfileData: false, diaExport: export)
            var requested = 0, found = 0, caches = 0
            if let chromium = source.arc ?? source.chrome, let layout = chromium.layout {
                for profile in chromium.profiles {
                    guard let cache = profile.favicons else { continue }
                    let urls = Set(
                        layout.spaces.filter { $0.profile == profile.id }.flatMap { $0.space.tabs.map(\.url) })
                    caches += 1; requested += urls.count
                    found += try cache.read(urls: urls, byteLimit: 8 * 1024 * 1024).count
                }
            }
            if let zen = source.zen, let layout = zen.organization {
                for profile in zen.profiles {
                    guard let cache = profile.favicons else { continue }
                    let urls = Set(
                        layout.spaces.flatMap { imported in
                            imported.space.tabs.filter {
                                (imported.tabProfiles[$0.id] ?? imported.profile) == profile.id
                            }.map(\.url)
                        })
                    caches += 1; requested += urls.count
                    found += try cache.read(urls: urls, byteLimit: 8 * 1024 * 1024).count
                }
            }
            counts.append(["caches": caches, "requested": requested, "found": found])
        }
        XCTAssertGreaterThan(counts[0]["found"] ?? 0, 0)
        try JSONSerialization.data(
            withJSONObject: ["sourceOrder": ["Arc", "Dia", "Zen"], "counts": counts],
            options: [.prettyPrinted, .sortedKeys]
        )
        .write(to: URL(fileURLWithPath: output))
    }

    private func scratch() throws -> URL {
        let base =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let directory = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func png(red: CGFloat, blue: CGFloat, size: Int = 32) throws -> Data {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let image = try XCTUnwrap(context.makeImage()), output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func cache(_ file: URL, gecko: Bool = false, rows: [(String, Data, Int)]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        let schema =
            gecko
            ? "CREATE TABLE moz_pages_w_icons(id INTEGER PRIMARY KEY,page_url TEXT); CREATE TABLE moz_icons_to_pages(page_id INTEGER,icon_id INTEGER); CREATE TABLE moz_icons(id INTEGER PRIMARY KEY,width INTEGER,expire_ms INTEGER,data BLOB);"
            : "CREATE TABLE icon_mapping(page_url TEXT,icon_id INTEGER); CREATE TABLE favicon_bitmaps(id INTEGER PRIMARY KEY,icon_id INTEGER,width INTEGER,height INTEGER,last_updated INTEGER,image_data BLOB);"
        XCTAssertEqual(sqlite3_exec(database, schema, nil, nil, nil), SQLITE_OK)
        for (index, row) in rows.enumerated() {
            let id = index + 1, url = row.0.replacingOccurrences(of: "'", with: "''")
            let blob = row.1.map { String(format: "%02x", $0) }.joined()
            let sql =
                gecko
                ? "INSERT INTO moz_pages_w_icons VALUES(\(id),'\(url)'); INSERT INTO moz_icons_to_pages VALUES(\(id),\(id)); INSERT INTO moz_icons VALUES(\(id),\(row.2),100,X'\(blob)');"
                : "INSERT INTO icon_mapping VALUES('\(url)',\(id)); INSERT INTO favicon_bitmaps VALUES(\(id),\(id),\(row.2),\(row.2),100,X'\(blob)');"
            XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        }
    }

    func testRasterCacheIsBoundedAndExactURLMatchedWithoutFollowingLinks() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let red = try png(red: 1, blue: 0), blue = try png(red: 0, blue: 1)
        let url = try XCTUnwrap(URL(string: "https://example.test/it's"))
        let missing = try XCTUnwrap(URL(string: "https://example.test/not-cached"))
        for gecko in [false, true] {
            let file = root.appendingPathComponent(gecko ? "gecko.sqlite" : "Favicons")
            try cache(
                file, gecko: gecko,
                rows: [
                    (url.absoluteString, red, 32), (url.absoluteString, blue, 16),
                    ("https://other.test/", blue, 32),
                    ("https://invalid.test/", Data("<svg/>".utf8), 32),
                    ("https://oversized.test/", try png(red: 1, blue: 0, size: 1025), 32),
                ])
            let before = try Data(contentsOf: file)
            let source = BrowserFaviconImport(file: file, format: gecko ? .gecko : .chromium)
            let urls = Set([
                url, missing, try XCTUnwrap(URL(string: "https://invalid.test/")),
                try XCTUnwrap(URL(string: "https://oversized.test/")),
            ])
            let images = try source.read(urls: urls, byteLimit: 1024 * 1024)
            XCTAssertEqual(Set(images.keys), [url])
            XCTAssertNotEqual(images[url], blue)
            XCTAssertTrue(try source.read(urls: [url], byteLimit: 1).isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), before)
            let linked = root.appendingPathComponent(gecko ? "linked-gecko" : "linked-chromium")
            try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: file)
            XCTAssertTrue(
                try BrowserFaviconImport(file: linked, format: source.format).read(urls: [url], byteLimit: 1024).isEmpty
            )
        }
    }

    @MainActor
    func testArcImportsIconsForEssentialsPinsAndTabsInTheirOwnProfileAndPersistsThem() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../tools/fixtures/arc-import-sidebar.json").standardizedFileURL
        let directory = root.appendingPathComponent("Application Support/Arc")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(contentsOf: fixture).write(to: directory.appendingPathComponent("StorableSidebar.json"))
        let parsed = try ArcSidebarImport(data: Data(contentsOf: fixture))
        let urls = Set(parsed.layout.spaces.flatMap { $0.space.tabs.map { $0.url.absoluteString } })
        for id in ["Default", "Profile 2"] {
            let image = try png(red: id == "Default" ? 1 : 0, blue: id == "Default" ? 0 : 1)
            try cache(
                directory.appendingPathComponent("User Data/\(id)/Favicons"),
                rows:
                    urls.map { ($0, image, 32) })
        }
        let source = LocalBrowserImport(source: .arc, library: root, includeProfileData: false)
        let plan = try XCTUnwrap(source.arc)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let original = store.workspace
        let report = await store.importArc(plan, categories: [.spaces])
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(Array(store.workspace.spaces.prefix(original.spaces.count)), original.spaces)
        let spaces = Array(store.workspace.spaces.dropFirst(original.spaces.count))
        XCTAssertTrue(spaces.flatMap(\.tabs).allSatisfy { $0.faviconData != nil })
        XCTAssertNotNil(spaces.flatMap(\.tabs).first { $0.isEssential }?.faviconData)
        XCTAssertNotNil(spaces.flatMap(\.tabs).first { $0.pinned && !$0.isEssential }?.faviconData)
        XCTAssertNotNil(spaces.flatMap(\.tabs).first { !$0.pinned }?.faviconData)
        XCTAssertNotEqual(spaces[0].tabs[0].faviconData, spaces[2].tabs[0].faviconData)
        XCTAssertEqual(try Workspace.load(from: store.workspaceURL), store.workspace)
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testAnIdleExclusiveCacheUsesAnIndependentSnapshotButPendingJournalsAreRefused() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Favicons"), address = "https://example.test/"
        try cache(file, rows: [(address, try png(red: 1, blue: 0), 32)])
        var lock: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &lock), SQLITE_OK)
        defer { sqlite3_close(lock) }
        XCTAssertEqual(
            sqlite3_exec(lock, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; COMMIT;", nil, nil, nil), SQLITE_OK)
        let before = try Data(contentsOf: file)
        let source = BrowserFaviconImport(file: file, format: .chromium)
        let url = try XCTUnwrap(URL(string: address))
        XCTAssertNotNil(try source.read(urls: [url], byteLimit: 1024 * 1024)[url])
        XCTAssertEqual(try Data(contentsOf: file), before)
        let journal = URL(fileURLWithPath: file.path + "-journal")
        try Data([1]).write(to: journal)
        XCTAssertThrowsError(try source.read(urls: [url], byteLimit: 1024 * 1024))
        try FileManager.default.removeItem(at: journal)
        let other = root.appendingPathComponent("other")
        try Data().write(to: other)
        try FileManager.default.createSymbolicLink(at: journal, withDestinationURL: other)
        XCTAssertThrowsError(try source.read(urls: [url], byteLimit: 1024 * 1024))
        try FileManager.default.removeItem(at: journal)
    }

    @MainActor
    func testChromeBookmarkIconsAreCopiedOnlyIntoTheNewDestination() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let address = "https://example.test/", image = try png(red: 1, blue: 0)
        let profile = root.appendingPathComponent("Application Support/Google/Chrome/Default")
        try cache(profile.appendingPathComponent("Favicons"), rows: [(address, image, 32)])
        let bookmarks: [String: Any] = [
            "roots": [
                "bookmark_bar": [
                    "type": "folder", "name": "Saved",
                    "children": [
                        ["type": "url", "name": "Example", "url": address]
                    ],
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: bookmarks).write(to: profile.appendingPathComponent("Bookmarks"))
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let original = store.workspace
        let source = LocalBrowserImport(source: .chrome, library: root, includeProfileData: false)
        let report = await store.importArc(try XCTUnwrap(source.chrome), categories: [.bookmarks])
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(Array(store.workspace.spaces.prefix(original.spaces.count)), original.spaces)
        let tabs = try XCTUnwrap(store.workspace.spaces.last).tabs
        XCTAssertEqual(tabs.count, 1)
        XCTAssertNotNil(tabs.first?.faviconData)
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testDiaAndZenOrganizationBringTheirStandardCachedIcons() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try png(red: 0, blue: 1), address = "https://example.test/"
        let export = root.appendingPathComponent("dia.md")
        try Data("# Home\n## Favorites\n- \(address)\n## Tabs\n- \(address)\n".utf8).write(to: export)
        try cache(
            root.appendingPathComponent("Application Support/Dia/User Data/Default/Favicons"),
            rows: [(address, image, 32)])
        let zen = root.appendingPathComponent("Application Support/zen/Profiles/test")
        try cache(zen.appendingPathComponent("favicons.sqlite"), gecko: true, rows: [(address, image, 32)])
        try JSONSerialization.data(withJSONObject: [
            "spaces": [
                ["uuid": "home", "name": "Home", "icon": "chrome://browser/skin/zen-icons/selectable/rocket.svg"]
            ],
            "tabs": [["zenSyncId": "tab", "zenWorkspace": "home", "entries": [["url": address]], "index": 1]],
        ]).write(to: zen.appendingPathComponent("zen-sessions.jsonlz4"))
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let dia = LocalBrowserImport(source: .dia, library: root, includeProfileData: false, diaExport: export)
        let spaceID = try XCTUnwrap(dia.preview().spaces.first?.id)
        let diaReport = await store.importArc(
            try XCTUnwrap(dia.chrome), categories: [.spaces], diaProfiles: [spaceID: "Default"])
        XCTAssertFalse(diaReport.hasFailures)
        let source = LocalBrowserImport(source: .zen, library: root, includeProfileData: false)
        let zenReport = await store.importZen(try XCTUnwrap(source.zen), categories: [.spaces])
        XCTAssertFalse(zenReport.hasFailures)
        let tabs = store.workspace.spaces.flatMap(\.tabs)
        XCTAssertEqual(tabs.count, 3)
        XCTAssertTrue(tabs.allSatisfy { $0.faviconData != nil })
        XCTAssertEqual(store.workspace.spaces.last?.symbol, "rocket.fill")
    }
}
