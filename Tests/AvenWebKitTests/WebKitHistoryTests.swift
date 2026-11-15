import AvenCore
import AvenWebKit
import Foundation
import SQLite3
import XCTest

final class WebKitHistoryTests: XCTestCase {
    func testCopiedHistoryStreamsRepeatedLongVisitsAndKeepsTheNewest() async throws {
        let directory = try importFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = String(repeating: "é", count: 2_500)
        let title = String(repeating: "é", count: 2_048)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let file = try firefoxFixture(
            in: directory,
            inserts: """
                INSERT INTO moz_places VALUES (1, 'https://example.test/\(payload)', '\(title)');
                WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM rows WHERE n < 12000)
                  INSERT INTO moz_historyvisits SELECT 1, 1799999999000000+n, 1 FROM rows;
                """)
        let target = directory.appendingPathComponent("Destination")
        let preview = try WebKitHistory.HistoryImport(database: file, now: now)
        XCTAssertEqual(preview.count, 1)
        XCTAssertEqual(preview.skipped, 11_999)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))

        let history = WebKitHistory(directory: target, now: { now })
        var workspace = Workspace()
        let profile = AvenProfile(name: "Selected import profile")
        workspace.profiles.append(profile)
        XCTAssertTrue(workspace.removeProfile(profile.id, isImporting: false))
        var activity = ProfileImportActivity()
        XCTAssertThrowsError(
            try activity.begin(profile.id, in: workspace, privateSession: false, compatibleEngine: true))
        XCTAssertFalse(activity.contains(profile.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))

        let destination = try XCTUnwrap(workspace.profiles.first?.id)
        let result = try await history.importHistory(preview, profile: destination)
        XCTAssertEqual(result, ProfileImportSummary(imported: 1, skipped: 11_999))
        let stored = try await history.matches("", profile: destination, limit: 2)
        XCTAssertEqual(stored.map(\.title), [title])
        let mostRecent = try XCTUnwrap(stored.first?.visitedAt.timeIntervalSince1970)
        XCTAssertEqual(mostRecent, 1_799_999_999.012, accuracy: 0.000001)
    }

    func testCopiedHistoryRejectsExpandedUniqueDestinationsBeforeCreatingHistory() throws {
        let directory = try importFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = String(repeating: "é", count: 2_500)
        let file = try firefoxFixture(
            in: directory,
            inserts: """
                WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM rows WHERE n < 2400)
                  INSERT INTO moz_places SELECT n, 'https://example.test/' || n || '/\(payload)', '' FROM rows;
                INSERT INTO moz_historyvisits SELECT id, 1799999999000000, 1 FROM moz_places;
                """)
        let fileSize = try XCTUnwrap(file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(fileSize, BrowserHistoryImport.maximumJSONSize)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertThrowsError(try WebKitHistory.HistoryImport(database: file, now: now)) { error in
            XCTAssertEqual(error.localizedDescription, WorkspaceMigrationError.oversizedFile.localizedDescription)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [file.lastPathComponent])
    }

    private func importFixtureDirectory() throws -> URL {
        let root =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func firefoxFixture(in directory: URL, inserts: String) throws -> URL {
        let file = directory.appendingPathComponent("places.sqlite")
        var sqlite: OpaquePointer?
        let opened = sqlite3_open(file.path, &sqlite)
        defer { sqlite3_close(sqlite) }
        XCTAssertEqual(opened, SQLITE_OK)
        let database = try XCTUnwrap(sqlite)
        XCTAssertEqual(
            sqlite3_exec(
                database,
                """
                CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT);
                CREATE TABLE moz_historyvisits(place_id INTEGER, visit_date INTEGER, visit_type INTEGER);
                \(inserts)
                """, nil, nil, nil), SQLITE_OK)
        return file
    }

    func testHistoryImportPreviewDeduplicatesAndCommitsOnlyRecentSanitizedDestinations() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = UUID()
        let other = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let history = WebKitHistory(directory: directory, now: { now })
        let preview = try WebKitHistory.HistoryImport(
            json: Data(
                """
                {"Browser History":[
                    {"url":"https://example.test/alpha","title":"Newest", "time_usec":1799999999000000},
                    {"url":"https://example.test/alpha","title":"Duplicate", "time_usec":1799999999000000},
                    {"url":"https://example.test/alpha","title":"Earlier", "time_usec":1799999998000000},
                    {"url":"https://example.test/beta?q=ok&access_token=secret#private", "title":"Sensitive title",
                     "time_usec":1799999997000000},
                    {"url":"https://user:password@example.test/reject", "time_usec":1799999996000000},
                    {"url":"https://example.test/expired","title":"Expired", "time_usec":1700000000000000}
                ]}
                """.utf8), now: now)
        XCTAssertEqual(preview.count, 2)
        XCTAssertEqual(preview.skipped, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

        let alpha = try XCTUnwrap(URL(string: "https://example.test/alpha"))
        try await history.record(alpha, title: "Other profile", profile: other, visitedAt: now)
        let first = try await history.importHistory(preview, profile: profile)
        XCTAssertEqual(first, ProfileImportSummary(imported: 2, skipped: 4))
        let second = try await history.importHistory(preview, profile: profile)
        XCTAssertEqual(second, ProfileImportSummary(imported: 0, skipped: 6))

        let reopened = WebKitHistory(directory: directory, now: { now })
        let rows = try await reopened.matches("", profile: profile, limit: 20)
        XCTAssertEqual(
            rows.map(\.url.absoluteString), ["https://example.test/alpha", "https://example.test/beta?q=ok"])
        XCTAssertEqual(rows.map(\.title), ["Newest", ""])
        let otherRows = try await reopened.matches("", profile: other, limit: 20)
        XCTAssertEqual(otherRows.map(\.title), ["Other profile"])
        try await reopened.clear(profile: profile)
        let cleared = try await reopened.matches("", profile: profile, limit: 20)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testHistoryPersistsMatchesAndIsolatesProfiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = UUID()
        let other = UUID()
        let base = Date(timeIntervalSince1970: 1000)
        let history = WebKitHistory(directory: directory, now: { base })
        let first = try XCTUnwrap(URL(string: "https://example.test/annual?lang=en&access_token=private#secret"))
        let safeFirst = try XCTUnwrap(URL(string: "https://example.test/annual?lang=en"))
        let second = try XCTUnwrap(URL(string: "https://example.test/budget"))
        try await history.record(first, title: "private", profile: profile, visitedAt: base)
        let sanitized = try await history.matches("", profile: profile, limit: 20)
        XCTAssertEqual(sanitized.map(\.url), [safeFirst])
        XCTAssertEqual(sanitized.map(\.title), [""])
        try await history.record(
            safeFirst, title: "Résumé 2026", profile: profile, visitedAt: base.addingTimeInterval(1))
        try await history.record(
            second, title: "Annual Budget", profile: profile, visitedAt: base.addingTimeInterval(2))
        try await history.record(safeFirst, title: "Other profile only", profile: other, visitedAt: base)
        let reopened = WebKitHistory(directory: directory, now: { base })
        let matching = try await reopened.matches("resume annual", profile: profile, limit: 20)
        XCTAssertEqual(matching.map(\.url), [safeFirst])
        XCTAssertEqual(matching.map(\.title), ["Résumé 2026"])
        let firstPage = try await reopened.matches("", profile: profile, limit: 1)
        let secondPage = try await reopened.matches("", profile: profile, limit: 1, offset: 1)
        XCTAssertEqual(firstPage.map(\.url), [second])
        XCTAssertEqual(secondPage.map(\.url), [safeFirst])
        let otherRows = try await reopened.matches("Annual", profile: other, limit: 20)
        XCTAssertEqual(otherRows.map(\.title), ["Other profile only"])
    }

    func testClearKeepsOtherProfileAndRejectsVisitStartedBeforeClear() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = WebKitHistory(directory: directory)
        let profile = UUID()
        let other = UUID()
        let url = try XCTUnwrap(URL(string: "https://example.test/a"))
        let earlier = Date()
        try await history.record(url, title: "Old visit", profile: profile, visitedAt: earlier)
        try await history.record(url, title: "Other visit", profile: other, visitedAt: earlier)
        try await history.clear(profile: profile)
        try await history.record(url, title: "Late in-flight visit", profile: profile, visitedAt: earlier)
        let reopened = WebKitHistory(directory: directory)
        let clearedRows = try await reopened.matches("", profile: profile, limit: 20)
        let otherRows = try await reopened.matches("", profile: other, limit: 20)
        XCTAssertTrue(clearedRows.isEmpty)
        XCTAssertEqual(otherRows.map(\.title), ["Other visit"])

        try await history.record(url, title: "New visit", profile: profile, visitedAt: earlier.addingTimeInterval(5))
        let latest = try await reopened.matches("", profile: profile, limit: 20)
        XCTAssertEqual(latest.map(\.title), ["New visit"])
    }

    func testExpiredHistoryIsPrunedOnAccess() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = UUID()
        let now = Date()
        let expired = now.addingTimeInterval(-91 * 24 * 60 * 60)
        let oldStore = WebKitHistory(directory: directory, now: { expired })
        let legacyURL = try XCTUnwrap(URL(string: "https://example.test/archive"))
        try await oldStore.record(legacyURL, title: "Expired", profile: profile, visitedAt: expired)
        let store = WebKitHistory(directory: directory, now: { now })
        let current = try await store.matches("", profile: profile, limit: 20)
        XCTAssertTrue(current.isEmpty)
        let afterPrune = try await oldStore.matches("", profile: profile, limit: 20)
        XCTAssertTrue(afterPrune.isEmpty)
    }

    func testHistoryAddressRejectsAuthorityCredentialsAndNonWebURLs() throws {
        for address in ["https://name:secret@example.test", "file:///Users/local/index.html", "about:blank"] {
            XCTAssertNil(WebKitHistory.historyAddress(try XCTUnwrap(URL(string: address))))
        }
        let address = try XCTUnwrap(URL(string: "https://example.test/a?q=a%2Bb%20c&X-Amz-%53ignature=private"))
        XCTAssertEqual(WebKitHistory.historyAddress(address)?.absoluteString, "https://example.test/a?q=a%2Bb%20c")
    }
}
