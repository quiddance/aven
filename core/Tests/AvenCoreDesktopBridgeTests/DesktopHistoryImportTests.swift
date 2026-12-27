import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopHistoryImportTests: XCTestCase {
    private final class Capture {
        var rows = [(String, String, Int64)]()

        func read(_ family: Int32, _ address: String, _ title: String, _ time: Int64) -> Int32 {
            desktopHistoryImportVisit(family, address, title, time, Unmanaged.passUnretained(self).toOpaque()) {
                context, url, name, micros in
                guard let context else { return }
                let capture = Unmanaged<Capture>.fromOpaque(context).takeUnretainedValue()
                capture.rows.append((String(cString: url), String(cString: name), micros))
            }
        }
    }

    func testExistingSecondsBasedHistoryKeepsItsDuplicateKey() throws {
        let timestamp: Int64 = 13_344_473_600_123_457
        let visit = try XCTUnwrap(
            BrowserHistoryImport.Visit(
                "https://one.test/", title: "One", microseconds: timestamp, chromiumDatabase: true,
                now: Date(timeIntervalSince1970: 1_700_000_001)))
        XCTAssertEqual(visit.time, Double(timestamp) / 1_000_000 - 11_644_473_600)
        XCTAssertEqual(visit.unixMicroseconds, 1_700_000_000_123_457)
    }

    func testDatabaseTimestampsRemainDistinctAtMicrosecondPrecision() {
        let visits = Capture()
        let unix: Int64 = 1_700_000_000_123_457
        let chromium = unix + 11_644_473_600_000_000
        XCTAssertEqual(visits.read(0, "https://one.test/", "Café", chromium), 1)
        XCTAssertEqual(visits.read(0, "https://one.test/", "", chromium + 1), 1)
        XCTAssertEqual(visits.read(1, "https://two.test/", "Zen", unix), 1)
        XCTAssertEqual(visits.rows.map { $0.0 }, ["https://one.test/", "https://one.test/", "https://two.test/"])
        XCTAssertEqual(visits.rows.map { $0.1 }, ["Café", "", "Zen"])
        XCTAssertEqual(visits.rows.map { $0.2 }, [unix, unix + 1, unix])
    }

    func testInvalidOrFutureRowsNeverReachTheSink() {
        let visits = Capture()
        let url = "https://one.test/"
        for value: Int64 in [.min, -1, 0, 11_644_473_600_000_000, .max] {
            XCTAssertEqual(visits.read(0, url, "", value), 0)
        }
        for value in [
            "file:///bad", "https://user@example.test/", "https://example.test/" + String(repeating: "a", count: 8192),
        ] {
            XCTAssertEqual(visits.read(1, value, "", 1), 0)
        }
        XCTAssertEqual(visits.read(2, url, "", 1), 0)
        XCTAssertEqual(desktopHistoryImportVisit(1, url, "No sink", 1, nil, nil), 0)
        var invalid: [CChar] = [-1, 0]
        XCTAssertEqual(
            desktopHistoryImportVisit(1, url, &invalid, 1, nil) { _, _, _, _ in XCTFail("Invalid title accepted") },
            0)
        XCTAssertNil(BrowserHistoryImport.Visit(url, title: "a\0b", microseconds: 1, now: Date()))
        XCTAssertTrue(visits.rows.isEmpty)
    }

    func testDatabaseQueriesUseTheSameFiltersAndOverflowSentinel() {
        func query(_ family: Int32) -> String {
            var sql = ""
            let status = withUnsafeMutablePointer(to: &sql) { pointer in
                desktopHistoryImportQuery(family, pointer) { context, text in
                    context?.assumingMemoryBound(to: String.self).pointee = String(cString: text)
                }
            }
            XCTAssertEqual(status, 1)
            return sql
        }
        let chrome = query(0)
        let zen = query(1)
        XCTAssertTrue(chrome.contains("u.hidden = 0"))
        XCTAssertTrue(zen.contains("v.visit_type IN (1, 2, 3, 5, 6, 9)"))
        for sql in [chrome, zen] {
            XCTAssertTrue(sql.contains("LIMIT 100001"))
            XCTAssertTrue(sql.contains("row_number() OVER (ORDER BY"))
            XCTAssertTrue(sql.contains("stamp DESC, visit DESC, page DESC"))
        }
        XCTAssertTrue(BrowserHistoryImport.databaseQuery(gecko: true, newestFirst: true).contains("v.visit_date DESC"))
        XCTAssertTrue(BrowserHistoryImport.databaseQuery(gecko: false, newestFirst: true).contains("v.visit_time DESC"))
        XCTAssertEqual(desktopHistoryImportQuery(2, nil) { _, _ in XCTFail("Invalid database family") }, 0)
        XCTAssertEqual(desktopHistoryImportQuery(0, nil, nil), 0)
    }
}
