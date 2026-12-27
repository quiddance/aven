extension BrowserHistoryImport {
    // Keep eligible visits and the overflow sentinel identical on all clients.
    private static func databaseSource(gecko: Bool) -> String {
        gecko
            ? """
            FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id
            WHERE v.visit_date > 0 AND v.visit_type IN (1, 2, 3, 5, 6, 9)
            """
            : """
            FROM visits v JOIN urls u ON u.id = v.url WHERE v.visit_time > 0 AND u.hidden = 0
            """
    }

    package static func databaseQuery(gecko: Bool, newestFirst: Bool) -> String {
        let columns = gecko ? "p.url, p.title, v.visit_date" : "u.url, u.title, v.visit_time"
        // The mobile preview keeps the newest visit itself and can consume wide rows without sorting them.
        let order = newestFirst ? " ORDER BY \(gecko ? "v.visit_date" : "v.visit_time") DESC" : ""
        return "SELECT \(columns) \(databaseSource(gecko: gecko))\(order) LIMIT \(maximumRows + 1)"
    }

    // Rank only integer keys. Sorting a repeated page's URL and title with every
    // visit could exhaust memory before the reader can apply its byte budget.
    // Only integer timestamps can identify a visit. Order directly on the
    // timestamp so a date index can supply the newest keys without a full scan.
    // The reader checks each ordinal before accepting a prefix.
    package static func recentDatabaseQuery(gecko: Bool) -> String {
        let page = gecko ? "p" : "u"
        let table = gecko ? "moz_places" : "urls"
        let time = gecko ? "v.visit_date" : "v.visit_time"
        // Limit before ranking. An unindexed input can be much larger than
        // the review window and the Windows SQLite reader sorts in memory.
        let order = "ORDER BY stamp DESC, visit DESC, page DESC"
        return """
            SELECT data.url, data.title, hit.stamp, hit.position
            FROM (
                SELECT page, stamp, row_number() OVER (\(order)) AS position
                FROM (
                    SELECT \(page).rowid AS page, \(time) AS stamp, v.rowid AS visit
                    \(databaseSource(gecko: gecko))
                    AND typeof(\(time)) = 'integer'
                    \(order) LIMIT \(maximumRows + 1)
                )
            ) hit CROSS JOIN \(table) data WHERE data.rowid = hit.page
            """
    }
}

#if canImport(SQLite3) && canImport(ObjectiveC)
    import Foundation
    import SQLite3

    extension BrowserHistoryImport {
        package init(database file: URL, live: Bool = false, now: Date) throws {
            var read = [Visit?]()
            try Self.readDatabase(file, live: live, newestFirst: true, now: now) { read.append($0) }
            self.init(read)
        }

        package static func readDatabase(
            _ file: URL, live: Bool = false, newestFirst: Bool = false, now: Date,
            consume: (Visit?) throws -> Void
        ) throws {
            let source = try ImportDatabase(file, live: live)
            let firefox = try source.hasTable("moz_historyvisits")
            var count = 0
            try source.read(databaseQuery(gecko: firefox, newestFirst: newestFirst)) { row in
                guard count < Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
                count += 1
                try autoreleasepool {
                    try consume(
                        Visit(
                            row.text(0) ?? "", title: row.text(1) ?? "", microseconds: row.integer(2),
                            chromiumDatabase: !firefox, now: now))
                }
            }
        }
    }

    package final class ImportDatabase {
        package struct Row {
            let statement: OpaquePointer

            package func text(_ column: Int32) -> String? {
                guard sqlite3_column_type(statement, column) == SQLITE_TEXT,
                    let bytes = sqlite3_column_text(statement, column)
                else { return nil }
                let count = Int(sqlite3_column_bytes(statement, column))
                guard count <= 32_768 else { return nil }
                return String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8)
            }

            package func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

            package func hasIntegers(_ columns: [Int32]) -> Bool {
                columns.allSatisfy { sqlite3_column_type(statement, $0) == SQLITE_INTEGER }
            }
        }

        private let database: OpaquePointer

        package init(_ file: URL, live: Bool = false) throws {
            let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard file.isFileURL, info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize
            else {
                throw ProfileDataImportError.invalidFile
            }
            guard size <= 512 * 1024 * 1024 else { throw WorkspaceMigrationError.oversizedFile }
            // Live profiles need SQLite locking and committed WAL data. Chosen backups remain isolated from sidecars.
            let uri = live ? file.absoluteString : file.absoluteString + "?immutable=1"
            var handle: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
            guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK,
                let handle
            else {
                sqlite3_close(handle)
                throw ProfileDataImportError.invalidFile
            }
            guard sqlite3_exec(handle, "PRAGMA trusted_schema=OFF", nil, nil, nil) == SQLITE_OK else {
                sqlite3_close(handle)
                throw ProfileDataImportError.invalidFile
            }
            if live { sqlite3_busy_timeout(handle, 250) }
            sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, 1_048_576)
            database = handle
        }

        deinit { sqlite3_close(database) }

        package func hasTable(_ name: String) throws -> Bool {
            var found = false
            try read("SELECT name FROM sqlite_schema WHERE type = 'table'") { found = found || $0.text(0) == name }
            return found
        }

        package func read(_ query: String, consume: (Row) throws -> Void) throws {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v3(database, query, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, nil) == SQLITE_OK,
                let statement
            else { throw ProfileDataImportError.unsupportedFormat }
            defer { sqlite3_finalize(statement) }
            var remaining = 20_000
            try withUnsafeMutablePointer(to: &remaining) { remaining in
                sqlite3_progress_handler(
                    database, 1000,
                    { context in
                        guard let remaining = context?.assumingMemoryBound(to: Int.self) else { return 1 }
                        remaining.pointee -= 1
                        return remaining.pointee <= 0 ? 1 : 0
                    }, remaining)
                defer { sqlite3_progress_handler(database, 0, nil, nil) }
                while true {
                    switch sqlite3_step(statement) {
                    case SQLITE_ROW: try consume(Row(statement: statement))
                    case SQLITE_DONE: return
                    default: throw ProfileDataImportError.invalidFile
                    }
                }
            }
        }
    }
#endif
