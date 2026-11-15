import AvenCore
import AvenWebKit
import Foundation
import XCTest

final class WebKitHistoryTests: XCTestCase {
    func testHistoryImportPreviewDeduplicatesAndCommitsOnlyRecentSanitizedDestinations() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = UUID()
        let other = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let history = WebKitHistory(directory: directory, now: { now })
        let source = try BrowserHistoryImport(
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
        let preview = WebKitHistory.HistoryImport(source, now: now)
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
