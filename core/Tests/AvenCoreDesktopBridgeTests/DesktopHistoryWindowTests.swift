#if canImport(SQLite3)
    import AvenCore
    import SQLite3
    import XCTest

    final class DesktopHistoryWindowTests: XCTestCase {
        func testRecentVisitsAndSentinelInBothDatabaseFamilies() throws {
            for gecko in [false, true] {
                try checkRecentVisits(gecko: gecko)
            }
        }

        private func checkRecentVisits(gecko: Bool) throws {
            var database: OpaquePointer?
            XCTAssertEqual(sqlite3_open(":memory:", &database), SQLITE_OK)
            let db = try XCTUnwrap(database)
            defer { sqlite3_close(db) }

            let chromium = """
                CREATE TABLE urls(id INTEGER PRIMARY KEY, url, title, hidden);
                CREATE TABLE visits(id INTEGER PRIMARY KEY, url, visit_time);
                INSERT INTO urls VALUES(1, 'https://one.test/', 'First', 0), (2, 'https://two.test/', 'Second', 0),
                                        (3, 'https://hidden.test/', '', 1);
                INSERT INTO visits VALUES(-1, 3, 999999), (-2, 2, 'invalid');
                """
            let zen = """
                CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url, title);
                CREATE TABLE moz_historyvisits(id INTEGER PRIMARY KEY, place_id, visit_date, visit_type);
                INSERT INTO moz_places VALUES(1, 'https://one.test/', 'First'), (2, 'https://two.test/', 'Second');
                INSERT INTO moz_historyvisits VALUES(-1, 2, 999999, 4), (-2, 2, 'invalid', 1);
                """
            let table = gecko ? "moz_historyvisits" : "visits"
            let kind = gecko ? ", 1" : ""
            let setup = """
                \(gecko ? zen : chromium)
                WITH RECURSIVE rows(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM rows WHERE n < 99999)
                INSERT INTO \(table) SELECT n, 1, n + 1\(kind) FROM rows;
                """
            XCTAssertEqual(sqlite3_exec(db, setup, nil, nil, nil), SQLITE_OK)
            let sql = BrowserHistoryImport.recentDatabaseQuery(gecko: gecko)
            for count in 99_999...100_002 {
                if count > 99_999 {
                    // Tied times sort by descending visit identity before applying the cutoff.
                    let add = "INSERT INTO \(table) VALUES(\(count), 2, 2\(kind))"
                    XCTAssertEqual(sqlite3_exec(db, add, nil, nil, nil), SQLITE_OK)
                }
                var statement: OpaquePointer?
                XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &statement, nil), SQLITE_OK)
                let row = try XCTUnwrap(statement)
                defer { sqlite3_finalize(row) }
                XCTAssertEqual(sqlite3_stmt_readonly(row), 1)
                let writes = sqlite3_total_changes(db)
                var seen = 0
                var step = sqlite3_step(row)
                while step == SQLITE_ROW {
                    seen += 1
                    let time = sqlite3_column_int64(row, 2)
                    guard time == max(2, 100_001 - seen), sqlite3_column_int64(row, 3) == seen else {
                        return XCTFail("Incorrect rank or timestamp at row \(seen) of \(count)")
                    }
                    if time == 2 {
                        let title = try XCTUnwrap(sqlite3_column_text(row, 1))
                        XCTAssertEqual(String(cString: title), seen == count ? "First" : "Second")
                    }
                    step = sqlite3_step(row)
                }
                XCTAssertEqual(step, SQLITE_DONE)
                XCTAssertEqual(seen, min(count, 100_001))
                XCTAssertEqual(sqlite3_total_changes(db), writes)
            }
        }
    }
#endif
