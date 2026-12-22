import CSQLite
import XCTest

@testable import AvenKit

final class ProfileDataImportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testHistoryFormatsKeepDatesAndExcludeUnsafeURLs() throws {
        try withScratch { folder in
            let safari = folder.appendingPathComponent("History.json")
            try Data(
                """
                {"metadata":{"data_type":"history","schema_version":1},"history":[
                {"url":"https://reading.example/story","title":"Story","time_usec":1799999990000000},
                {"url":"https://name:secret@example.invalid/","time_usec":1799999990000000},
                {"url":"javascript:example","time_usec":1799999990000000},
                {"url":"https://future.example/","time_usec":1800000001000000}]}
                """.utf8
            ).write(to: safari)
            let history = try BrowserHistoryImport(file: safari, now: now)
            XCTAssertEqual(history.count, 1)
            XCTAssertEqual(history.skipped, 3)
            XCTAssertEqual(history.visits.first?.time, 1_799_999_990)

            let chrome = folder.appendingPathComponent("Chrome History.json")
            try Data(
                """
                {"Browser History":[{"url":"https://chrome.example/","title":"Fixture","time_usec":1799999991000000}]}
                """.utf8
            ).write(to: chrome)
            XCTAssertEqual(try BrowserHistoryImport(file: chrome, now: now).visits.first?.time, 1_799_999_991)
        }
    }

    func testFirefoxAndChromiumDatabaseHistoryUseTheirOwnEpochs() throws {
        try withScratch { folder in
            let firefox = folder.appendingPathComponent("places.sqlite")
            try database(
                at: firefox,
                """
                CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
                CREATE TABLE moz_historyvisits (place_id INTEGER, visit_date INTEGER, visit_type INTEGER);
                INSERT INTO moz_places VALUES (1, 'https://history.example/', 'Firefox fixture');
                INSERT INTO moz_historyvisits VALUES (1, 1799999991000000, 1), (1, 1799999992000000, 4);
                """)
            let gecko = try BrowserHistoryImport(file: firefox, now: now)
            XCTAssertEqual(gecko.visits.map(\.time), [1_799_999_991])

            let chromium = folder.appendingPathComponent("History")
            try database(
                at: chromium,
                """
                CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, hidden INTEGER);
                CREATE TABLE visits (url INTEGER, visit_time INTEGER);
                INSERT INTO urls VALUES (1, 'https://history.example/', 'Chromium fixture', 0);
                INSERT INTO visits VALUES (1, 13444473593000000);
                """)
            let chrome = try BrowserHistoryImport(file: chromium, now: now)
            XCTAssertEqual(chrome.visits.map(\.time), [1_799_999_993])
        }
    }

    func testFirefoxCookieBackupRetainsFlagsAndSkipsContainers() throws {
        try withScratch { folder in
            let file = folder.appendingPathComponent("cookies.sqlite")
            try database(
                at: file,
                """
                PRAGMA user_version=16;
                CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT, path TEXT, isSecure INTEGER,
                    isHttpOnly INTEGER, sameSite INTEGER, expiry INTEGER, originAttributes TEXT,
                    isPartitionedAttributeSet INTEGER, schemeMap INTEGER);
                INSERT INTO moz_cookies VALUES
                    ('.profile.example', 'dummy', 'fixture', '/', 1, 1, 256, 1800000010000, '', 0, 2),
                    ('profile.example', 'container', 'fixture', '/', 1, 1, 1, 1800000010000, '^userContextId=1', 0, 2),
                    ('profile.example', 'partition', 'fixture', '/', 1, 1, 1, 1800000010000, '', 1, 2),
                    ('profile.example', 'expired', 'fixture', '/', 1, 1, 1, 1799999999000, '', 0, 2);
                """)
            let batch = try BrowserCookieImport(file: file, now: now)
            let cookie = try XCTUnwrap(batch.cookies.first)
            XCTAssertEqual(batch.count, 1)
            XCTAssertEqual(batch.skipped, 3)
            XCTAssertEqual(cookie.host, "profile.example")
            XCTAssertFalse(cookie.hostOnly)
            XCTAssertTrue(cookie.httpOnly)
            XCTAssertTrue(cookie.secure)
            XCTAssertEqual(cookie.sameSite, -1)
            XCTAssertEqual(cookie.expires, 1_800_000_010)
        }
    }

    func testPortableCookieRequiresSecurityFlagsAndPreservesSessionScope() throws {
        try withScratch { folder in
            let file = folder.appendingPathComponent("cookies.json")
            try Data(
                """
                [
                  {"domain":"profile.example","name":"dummy","value":"fixture","path":"/", "secure":true,
                   "httpOnly":true,"hostOnly":true,"session":true,"sameSite":"strict"},
                  {"domain":"profile.example","name":"missing","value":"fixture","path":"/", "secure":true,
                   "hostOnly":true,"session":true,"sameSite":"strict"},
                  {"domain":"profile.example","name":"partitioned","value":"fixture","path":"/", "secure":true,
                   "httpOnly":true,"hostOnly":true,"session":true,"sameSite":"strict",
                   "partitionKey":{"topLevelSite":"https://other.example"}}
                ]
                """.utf8
            ).write(to: file)
            let batch = try BrowserCookieImport(file: file, now: now)
            XCTAssertEqual(batch.count, 1)
            XCTAssertEqual(batch.skipped, 2)
            let cookie = try XCTUnwrap(batch.cookies.first)
            XCTAssertNil(cookie.expires)
            XCTAssertTrue(cookie.hostOnly)
            XCTAssertEqual(cookie.sameSite, 2)
        }
    }

    func testDirectChromiumDiscoveryKeepsSourceProfilesAndRejectsLinkedFiles() throws {
        try withScratch { library in
            let root = library.appendingPathComponent("Application Support/Google/Chrome")
            let profile = root.appendingPathComponent("Profile 2")
            try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            try Data(#"{"profile":{"last_used":"Profile 2"}}"#.utf8)
                .write(to: root.appendingPathComponent("Local State"))
            let bookmarks = profile.appendingPathComponent("Bookmarks")
            let source = Data(
                """
                {"roots":{"meta_info":{},"bookmark_bar":{"name":"Saved","type":"folder","children":[
                {"name":"A fixture","type":"url","url":"https://bookmarks.example/"},
                {"name":"Local file","type":"url","url":"file:///Users/test/secret"}]}}}
                """.utf8)
            try source.write(to: bookmarks)
            try FileManager.default.createSymbolicLink(
                at: profile.appendingPathComponent("History"), withDestinationURL: bookmarks)

            let plan = LocalBrowserImport(source: .chrome, library: library, includeProfileData: true)
            XCTAssertEqual(plan.categories, [.bookmarks])
            let detected = try XCTUnwrap(plan.chrome?.profiles.first { $0.id == "Profile 2" })
            XCTAssertNil(detected.files[.history])
            let file = try XCTUnwrap(detected.files[.bookmarks]?.first)
            let imported = try BookmarkImport.chromium(LocalBrowserImport.read(file, limit: 16 * 1024 * 1024))
            var space = Workspace().spaces[0]
            let summary = imported.addPins(to: &space)
            XCTAssertEqual(summary.pins, 1)
            XCTAssertEqual(summary.skipped, 1)
            XCTAssertEqual(space.tabs.first?.url.host, "bookmarks.example")
            XCTAssertTrue(space.folders.allSatisfy(\.collapsed))
            XCTAssertEqual(try Data(contentsOf: bookmarks), source)
        }
    }

    func testFirefoxFallbackIgnoresAnUnrelatedLinkButNeverFollowsALinkedDefault() throws {
        try withScratch { library in
            let manager = FileManager.default
            let root = library.appendingPathComponent("Application Support/Firefox")
            let profile = root.appendingPathComponent("Profiles/only")
            try manager.createDirectory(at: profile, withIntermediateDirectories: true)
            let places = profile.appendingPathComponent("places.sqlite")
            try Data([1]).write(to: places)
            try manager.createSymbolicLink(
                at: root.appendingPathComponent("Profiles/unrelated"), withDestinationURL: places)
            func plan() -> LocalBrowserImport {
                LocalBrowserImport(source: .firefox, library: library, includeProfileData: true)
            }
            XCTAssertEqual(plan().categories, [.bookmarks, .history])
            try manager.createSymbolicLink(
                at: root.appendingPathComponent("Profiles/linked"), withDestinationURL: profile)
            try Data("[InstallTest]\nDefault=Profiles/linked\n".utf8).write(
                to: root.appendingPathComponent("profiles.ini"))
            XCTAssertEqual(plan().discoveryIssue, .linked)
        }
    }

    func testDirectGeckoImportUsesCommittedWALAndKeepsOnlyBookmarkRoots() throws {
        try withScratch { library in
            let root = library.appendingPathComponent("Application Support/Firefox")
            let profile = root.appendingPathComponent("Profiles/test.default")
            try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            try Data("[InstallTest]\nDefault=Profiles/test.default\n".utf8)
                .write(to: root.appendingPathComponent("profiles.ini"))
            let places = profile.appendingPathComponent("places.sqlite")
            var writer: OpaquePointer?
            defer { sqlite3_close(writer) }
            XCTAssertEqual(sqlite3_open(places.path, &writer), SQLITE_OK)
            let visit = Int64(Date().addingTimeInterval(-60).timeIntervalSince1970 * 1_000_000)
            let schema = """
                PRAGMA journal_mode=WAL;
                PRAGMA wal_autocheckpoint=0;
                CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
                CREATE TABLE moz_historyvisits (place_id INTEGER, visit_date INTEGER, visit_type INTEGER);
                CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, parent INTEGER, guid TEXT, title TEXT,
                    type INTEGER, fk INTEGER, position INTEGER);
                INSERT INTO moz_places VALUES (1, 'https://gecko.example/', 'Gecko fixture');
                INSERT INTO moz_historyvisits VALUES (1, \(visit), 1);
                INSERT INTO moz_bookmarks VALUES (1, 0, 'toolbar_____', 'Toolbar', 2, NULL, 0),
                    (2, 1, 'bookmark', 'Saved', 1, 1, 0), (3, 0, 'tags________', 'Tags', 2, NULL, 1),
                    (4, 3, 'tagged', 'Tag reference', 1, 1, 0);
                """
            XCTAssertEqual(sqlite3_exec(writer, schema, nil, nil, nil), SQLITE_OK)
            let expiry = (visit / 1000) + 86_400_000
            try database(
                at: profile.appendingPathComponent("cookies.sqlite"),
                """
                PRAGMA user_version=17;
                CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT, path TEXT, isSecure INTEGER,
                    isHttpOnly INTEGER, sameSite INTEGER, expiry INTEGER, originAttributes TEXT,
                    isPartitionedAttributeSet INTEGER, schemeMap INTEGER);
                INSERT INTO moz_cookies VALUES
                    ('gecko.example', 'fixture', 'value', '/', 1, 1, 2, \(expiry), '', 0, 2),
                    ('gecko.example', 'container', 'value', '/', 1, 1, 2, \(expiry), '^userContextId=1', 0, 2);
                """)
            let plan = LocalBrowserImport(source: .firefox, library: library, includeProfileData: true)
            XCTAssertEqual(plan.categories, [.bookmarks, .history, .cookies])
            guard case .history(let history) = try plan.read(.history),
                case .bookmarks(let bookmarks) = try plan.read(.bookmarks),
                case .cookies(let cookies) = try plan.read(.cookies)
            else { return XCTFail("Expected history, bookmarks and cookies") }
            XCTAssertEqual(history.count, 1)
            XCTAssertEqual(cookies.count, 1)
            XCTAssertEqual(cookies.skipped, 1)
            let summary = bookmarks.preview(in: Workspace().spaces[0])
            XCTAssertEqual(summary.pins, 1)
            XCTAssertEqual(summary.duplicates, 0)
            var space = Workspace().spaces[0]
            _ = bookmarks.addPins(to: &space)
            XCTAssertFalse(space.folders.isEmpty)
            XCTAssertTrue(space.folders.allSatisfy(\.collapsed))
            XCTAssertEqual(
                LocalBrowserImport(source: .firefox, library: library, includeProfileData: false).categories,
                [.bookmarks])
        }
    }

    func testDirectSafariImportOffersOnlyReadableBookmarks() throws {
        try withScratch { library in
            let safari = library.appendingPathComponent("Safari")
            try FileManager.default.createDirectory(at: safari, withIntermediateDirectories: true)
            XCTAssertTrue(
                LocalBrowserImport(source: .safari, library: library, includeProfileData: true).categories.isEmpty)
            let document = [
                "Children": [
                    [
                        "Title": "Reading List",
                        "Children": [
                            [
                                "URLString": "https://safari.example/", "URIDictionary": ["title": "A saved page"],
                            ]
                        ],
                    ]
                ]
            ]
            try PropertyListSerialization.data(fromPropertyList: document, format: .binary, options: 0)
                .write(to: safari.appendingPathComponent("Bookmarks.plist"))

            let plan = LocalBrowserImport(source: .safari, library: library, includeProfileData: true)
            XCTAssertEqual(plan.categories, [.bookmarks])
            guard case .bookmarks(let bookmarks) = try plan.read(.bookmarks) else {
                return XCTFail("Expected bookmarks")
            }
            var space = Workspace().spaces[0]
            XCTAssertEqual(bookmarks.addPins(to: &space).pins, 1)
            XCTAssertEqual(space.folders.first?.name, "Reading List")
            XCTAssertEqual(space.folders.first?.collapsed, true)
            let moved = library.appendingPathComponent("Moved")
            try FileManager.default.moveItem(at: safari, to: moved)
            let manual = try XCTUnwrap(
                LocalBrowserImport.discover(
                    source: .safari, includeProfileData: true, diaExport: nil, selectedFolder: moved,
                    requiresSelection: true, library: library))
            XCTAssertEqual(manual.categories, [.bookmarks])
            XCTAssertEqual(manual.preview().bookmarks?.pins, 1)
        }
    }

    private func withScratch(_ body: (URL) throws -> Void) throws {
        let root =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func database(at file: URL, _ query: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, query, nil, nil, nil), SQLITE_OK)
    }
}

extension ProfileDataImportTests {
    func testMovedGeckoRootsAndSingleProfilesDoNotReadSiblingData() throws {
        try withScratch { library in
            let root = library.appendingPathComponent("Moved")
            let profiles = root.appendingPathComponent("Profiles")
            let selected = profiles.appendingPathComponent("second")
            for name in ["first", "second"] {
                let profile = profiles.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
                try database(at: profile.appendingPathComponent("places.sqlite"), "CREATE TABLE moz_places(id INTEGER)")
            }
            try Data("[InstallX]\nDefault=Profiles/first".utf8).write(to: root.appendingPathComponent("profiles.ini"))
            func plan(_ source: LocalBrowserImport.Source, _ folder: URL) throws -> LocalBrowserImport {
                try XCTUnwrap(
                    LocalBrowserImport.discover(
                        source: source, includeProfileData: true, diaExport: nil, selectedFolder: folder,
                        requiresSelection: true, library: library))
            }
            try database(at: selected.appendingPathComponent("cookies.sqlite"), "CREATE TABLE moz_cookies(id INTEGER)")
            XCTAssertEqual(try plan(.firefox, root).categories, [.bookmarks, .history])
            XCTAssertEqual(try plan(.firefox, profiles).discoveryIssue, .unsupportedLayout)
            XCTAssertTrue(try plan(.firefox, selected).categories.contains(.cookies))
            XCTAssertEqual(try plan(.zen, root).zen?.profiles.count, 2)
            XCTAssertEqual(try plan(.zen, profiles).zen?.profiles.count, 2)
            XCTAssertEqual(try plan(.zen, selected).zen?.profiles.map(\.id), ["second/0"])
        }
    }
}
