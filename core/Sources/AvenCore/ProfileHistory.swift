#if canImport(SQLite3) && canImport(ObjectiveC)
    import Foundation
    import SQLite3

    package actor ProfileHistory {
        private static let retentionInterval: TimeInterval = 90 * 24 * 60 * 60

        private let directory: URL
        private let now: @Sendable () -> Date
        private var lastPruned: [UUID: Date] = [:]
        private var connections: [UUID: HistoryDatabase] = [:]
        private var clearedAt: [UUID: Date] = [:]

        package init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
            self.directory = directory
            self.now = now
        }

        package struct HistoryImport: Sendable {
            fileprivate struct Destination: Sendable {
                let title: String
                let time: Double
                var frequency = 1
            }

            fileprivate let destinations: [String: Destination]
            package var count: Int { destinations.count }
            package let skipped: Int

            package init(_ history: BrowserHistoryImport, now: Date = Date()) throws {
                try self.init(now: now, rejected: history.skipped) { add in
                    for visit in history.visits { try add(visit) }
                }
            }

            package init(json data: Data, now: Date) throws {
                try self.init(now: now) { try BrowserHistoryImport.readJSON(data, now: now, consume: $0) }
            }

            package init(database file: URL, now: Date) throws {
                try self.init(now: now) { try BrowserHistoryImport.readDatabase(file, now: now, consume: $0) }
            }

            private init(
                now: Date, rejected: Int = 0, read: ((BrowserHistoryImport.Visit?) throws -> Void) throws -> Void
            ) throws {
                let cutoff = now.timeIntervalSince1970 - ProfileHistory.retentionInterval
                var destinations = [String: Destination]()
                var times: [String: Set<Double>] = [:]
                var rows = 0
                var retainedBytes = 0
                try read { visit in
                    rows += 1
                    guard let visit, visit.time >= cutoff, let url = URL(string: visit.url),
                        let destination = ProfileHistory.destination(for: url)
                    else { return }
                    let address = destination.url.absoluteString
                    times[address, default: []].insert(visit.time)
                    let existing = destinations[address]
                    if let existing, existing.time >= visit.time { return }
                    let title = destination.hasSensitiveFields ? "" : visit.title
                    if let existing {
                        retainedBytes -= existing.title.utf8.count
                    } else {
                        retainedBytes += address.utf8.count
                    }
                    retainedBytes += title.utf8.count
                    guard retainedBytes <= BrowserHistoryImport.maximumJSONSize else {
                        throw WorkspaceMigrationError.oversizedFile
                    }
                    destinations[address] = Destination(title: title, time: visit.time)
                }
                for (address, visits) in times { destinations[address]?.frequency = visits.count }
                self.destinations = destinations
                skipped = rejected + rows - destinations.count
            }
        }

        package func importHistory(_ history: HistoryImport, profile: UUID) throws -> ProfileImportSummary {
            let cutoff = cutoff.timeIntervalSince1970
            let eligible = history.destinations.filter { $0.value.time >= cutoff }
            guard !eligible.isEmpty else {
                return ProfileImportSummary(imported: 0, parsed: history.count, rejected: history.skipped)
            }
            let database = try database(for: profile)
            var imported = 0
            try database.write("BEGIN IMMEDIATE")
            do {
                for (url, visit) in eligible {
                    try database.write(
                        """
                        INSERT INTO visit(url, title, visited, visits) VALUES (?, ?, ?, ?)
                        ON CONFLICT(url) DO UPDATE SET
                            title = CASE WHEN excluded.visited > visit.visited THEN excluded.title ELSE visit.title END,
                            visited = MAX(visit.visited, excluded.visited), visits = MAX(visit.visits, excluded.visits)
                        WHERE excluded.visited > visit.visited OR excluded.visits > visit.visits
                        """,
                        [.text(url), .text(visit.title), .number(visit.time), .integer(visit.frequency)])
                    imported += database.changes
                }
                try database.write("COMMIT")
            } catch {
                try? database.write("ROLLBACK")
                throw error
            }
            return ProfileImportSummary(imported: imported, parsed: history.count, rejected: history.skipped)
        }

        package func record(
            _ url: URL, title: String, profile: UUID, visitedAt: Date, isTitleUpdate: Bool = false
        ) throws {
            guard let destination = Self.destination(for: url),
                visitedAt.timeIntervalSince1970.isFinite,
                visitedAt >= cutoff,
                clearedAt[profile].map({ visitedAt > $0 }) ?? true
            else { return }
            let database = try database(for: profile)
            try pruneExpired(in: database, profile: profile)
            if isTitleUpdate {
                // An update cannot create a visit skipped while history was disabled.
                guard !destination.hasSensitiveFields, !title.isEmpty else { return }
                try database.write(
                    "UPDATE visit SET title = ? WHERE url = ? AND visited = ?",
                    [
                        .text(String(title.prefix(2048))), .text(destination.url.absoluteString),
                        .number(visitedAt.timeIntervalSince1970),
                    ])
                return
            }
            try database.write(
                """
                INSERT INTO visit(url, title, visited) VALUES (?, ?, ?)
                ON CONFLICT(url) DO UPDATE SET title = excluded.title, visited = excluded.visited,
                    visits = visit.visits + (excluded.visited > visit.visited)
                WHERE excluded.visited > visit.visited
                    OR (excluded.visited = visit.visited AND excluded.title != '')
                """,
                [
                    .text(destination.url.absoluteString),
                    .text(destination.hasSensitiveFields ? "" : String(title.prefix(2048))),
                    .number(visitedAt.timeIntervalSince1970),
                ]
            )
        }

        package func matches(
            _ query: String, profile: UUID, limit: Int, offset: Int = 0, frequent: Bool = false
        ) throws -> [HistoryMatch] {
            guard query.utf8.count <= 8192, (1...101).contains(limit), offset >= 0 else { return [] }
            let terms = query.split(whereSeparator: \.isWhitespace)
            guard terms.count <= 32 else { return [] }
            let (sql, values) = Self.lookup(terms: terms, limit: limit, offset: offset, frequent: frequent)
            let database = try database(for: profile)
            try pruneExpired(in: database, profile: profile)
            let statement = try database.statement(sql, [.number(cutoff.timeIntervalSince1970)] + values)
            defer { sqlite3_finalize(statement) }
            var rows: [HistoryMatch] = []
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                if let url = sqlite3_column_text(statement, 0), let title = sqlite3_column_text(statement, 1),
                    let row = HistoryMatch(
                        snapshot: [
                            "url": String(cString: url), "title": String(cString: title),
                            "visited": sqlite3_column_double(statement, 2),
                            "visits": Int(sqlite3_column_int64(statement, 3)),
                        ]),
                    Self.historyAddress(row.url) == row.url
                {
                    rows.append(row)
                }
                result = sqlite3_step(statement)
            }
            guard result == SQLITE_DONE else { throw database.error }
            return rows
        }

        package func suggestions(_ query: String, profile: UUID) throws -> [HistoryMatch] {
            let recent = try matches(query, profile: profile, limit: 101)
            guard recent.count == 101 else { return recent }
            return try recent + matches(query, profile: profile, limit: 64, frequent: true)
        }

        package static func ranked(_ local: [HistoryMatch], legacy: [HistoryMatch]) -> [HistoryMatch] {
            var rows: [URL: HistoryMatch] = [:]
            for row in local + legacy {
                // Legacy imports can overlap. Keep the newest metadata and the greatest known frequency.
                if let prior = rows[row.url] {
                    let newest = prior.visitedAt >= row.visitedAt ? prior : row
                    rows[row.url] = HistoryMatch(snapshot: [
                        "url": row.url.absoluteString, "title": newest.title,
                        "visited": newest.visitedAt.timeIntervalSince1970,
                        "visits": max(row.visitCount, prior.visitCount),
                    ])
                } else {
                    rows[row.url] = row
                }
            }
            return HistoryMatch.ranked(Array(rows.values))
        }

        package func clear(profile: UUID) throws {
            try database(for: profile).write("DELETE FROM visit")
            clearedAt[profile] = now()
        }

        private var cutoff: Date { now().addingTimeInterval(-Self.retentionInterval) }

        private func pruneExpired(in database: HistoryDatabase, profile: UUID) throws {
            let date = now()
            guard lastPruned[profile].map({ date.timeIntervalSince($0) >= 3600 }) ?? true else { return }
            try database.write("DELETE FROM visit WHERE visited < ?", [.number(cutoff.timeIntervalSince1970)])
            lastPruned[profile] = date
        }

        private func database(for profile: UUID) throws -> HistoryDatabase {
            if let connection = connections[profile] { return connection }
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            #if os(iOS)
                var protectedDirectory = directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try protectedDirectory.setResourceValues(values)
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: directory.path)
            #endif
            let connection = try HistoryDatabase(url: directory.appendingPathComponent("\(profile.uuidString).sqlite"))
            connections[profile] = connection
            return connection
        }

        package static func historyAddress(_ url: URL) -> URL? { destination(for: url)?.url }

        private static func destination(for url: URL) -> (url: URL, hasSensitiveFields: Bool)? {
            guard url.absoluteString.utf8.count <= 16_384,
                url.user == nil, url.password == nil, WebsiteProfile.host(of: url) != nil,
                var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return nil }
            let sensitiveFields: Set<String> = [
                "access_token", "api_key", "apikey", "auth", "auth_token", "authorization", "client_secret", "code",
                "credential", "credentials", "id_token", "jwt", "otp", "pass", "passwd", "password", "refresh_token",
                "secret", "session_token", "signature", "sig", "token",
            ]
            var hasSensitiveFields = parts.fragment != nil
            if let items = parts.percentEncodedQueryItems {
                let publicItems = items.filter {
                    let decoded = $0.name.removingPercentEncoding ?? $0.name
                    let name = decoded.lowercased().replacingOccurrences(of: "-", with: "_")
                    return !sensitiveFields.contains(name) && !name.hasSuffix("_token") && !name.hasSuffix("_signature")
                }
                if publicItems.count < items.count {
                    hasSensitiveFields = true
                    parts.percentEncodedQueryItems = publicItems.isEmpty ? nil : publicItems
                }
            }
            parts.fragment = nil
            return parts.url.map { ($0, hasSensitiveFields) }
        }

        private static func lookup(terms: [Substring], limit: Int, offset: Int, frequent: Bool) -> (
            String, [HistoryDatabase.Value]
        ) {
            let filters = terms.map { _ in "(instr(fold(title), ?) > 0 OR instr(fold(url), ?) > 0)" }
            let condition = (["visited >= ?"] + filters).joined(separator: " AND ")
            let order = frequent ? "visits DESC, visited DESC, url" : "visited DESC, url"
            let sql =
                "SELECT url, title, visited, visits FROM visit WHERE " + condition
                + " ORDER BY " + order + " LIMIT ? OFFSET ?"
            let values: [HistoryDatabase.Value] = terms.flatMap { term -> [HistoryDatabase.Value] in
                let text = HistoryDatabase.fold(String(term))
                return [.text(text), .text(text)]
            }
            return (sql, values + [.integer(limit), .integer(offset)])
        }
    }

    private final class HistoryDatabase {
        enum Value { case text(String), number(Double), integer(Int) }

        private let handle: OpaquePointer
        var error: CocoaError { CocoaError(.fileReadUnknown) }
        var changes: Int { Int(sqlite3_changes(handle)) }

        init(url: URL) throws {
            var connection: OpaquePointer?
            let status = sqlite3_open_v2(
                url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
            guard status == SQLITE_OK, let connection else {
                if let connection { sqlite3_close(connection) }
                throw CocoaError(.fileReadUnknown)
            }
            handle = connection
            sqlite3_busy_timeout(handle, 1000)
            guard
                sqlite3_create_function_v2(
                    handle, "fold", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil,
                    { context, _, inputs in
                        guard let value = inputs?[0], let text = sqlite3_value_text(value) else {
                            sqlite3_result_null(context)
                            return
                        }
                        let folded = HistoryDatabase.fold(String(cString: text))
                        sqlite3_result_text(context, folded, -1, HistoryDatabase.transient)
                    }, nil, nil, nil
                ) == SQLITE_OK
            else { throw error }
            let schema = """
                PRAGMA secure_delete = ON;
                CREATE TABLE IF NOT EXISTS visit(url TEXT PRIMARY KEY, title TEXT NOT NULL, visited REAL NOT NULL);
                CREATE INDEX IF NOT EXISTS visit_date ON visit(visited DESC, url);
                """
            guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else { throw error }
            // Existing iOS history has one row per destination and no frequency column.
            if sqlite3_table_column_metadata(handle, nil, "visit", "visits", nil, nil, nil, nil, nil) != SQLITE_OK {
                try write("ALTER TABLE visit ADD COLUMN visits INTEGER NOT NULL DEFAULT 1")
            }

        }

        deinit { sqlite3_close(handle) }

        private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        static func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }

        func write(_ sql: String, _ values: [Value] = []) throws {
            let statement = try statement(sql, values)
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
        }

        func statement(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error }
            for (offset, value) in values.enumerated() {
                let index = Int32(offset + 1)
                let result: Int32
                switch value {
                case .text(let text): result = sqlite3_bind_text(statement, index, text, -1, Self.transient)
                case .number(let number): result = sqlite3_bind_double(statement, index, number)
                case .integer(let number): result = sqlite3_bind_int64(statement, index, Int64(number))
                }
                guard result == SQLITE_OK else {
                    sqlite3_finalize(statement)
                    throw error
                }
            }
            return statement
        }
    }
#endif
