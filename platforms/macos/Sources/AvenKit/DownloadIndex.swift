import AvenCore
import Foundation
import CSQLite

private enum SQLValue { case text(String), number(Double), integer(Int64), data(Data), null }
private final class DownloadDatabase {
    let handle: OpaquePointer
    private var closed = false
    init(_ url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var connection: OpaquePointer?
        guard sqlite3_open_v2(url?.path ?? ":memory:", &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let connection else {
            if let connection { sqlite3_close(connection) }; throw CocoaError(.fileReadUnknown)
        }
        handle = connection
        sqlite3_busy_timeout(handle, 2000)
    }
    deinit { close() }
    func close() { if !closed { sqlite3_close(handle); closed = true } }
    func execute(_ sql: String) throws {
        guard !closed else { throw CocoaError(.fileReadUnknown) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }
    var error: NSError { NSError(domain: "Aven.DownloadIndex", code: Int(sqlite3_errcode(handle)), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(handle))]) }
    func statement(_ sql: String, _ values: [SQLValue] = []) throws -> OpaquePointer {
        guard !closed else { throw CocoaError(.fileReadUnknown) }
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else { throw error }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1), result: Int32
            switch value {
            case .text(let text): result = sqlite3_bind_text(pointer, i, text, -1, copy)
            case .number(let number): result = sqlite3_bind_double(pointer, i, number)
            case .integer(let number): result = sqlite3_bind_int64(pointer, i, number)
            case .data(let data): result = data.withUnsafeBytes { sqlite3_bind_blob(pointer, i, $0.baseAddress, Int32(data.count), copy) }
            case .null: result = sqlite3_bind_null(pointer, i)
            }
            if result != SQLITE_OK { sqlite3_finalize(pointer); throw error }
        }
        return pointer
    }
    func write(_ sql: String, _ values: [SQLValue]) throws {
        let statement = try statement(sql, values); defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw error }
    }
}

public actor DownloadIndex {
    public static let pageSize = 80
    private let db: DownloadDatabase
    // Keep recent file IDs in memory only. Bridging to Swift URL here would freeze the original path.
    private let liveFiles = NSCache<NSString, NSURL>()

    public init(url: URL?) throws {
        db = try DownloadDatabase(url)
        liveFiles.countLimit = Self.pageSize
        if url == nil { try db.execute("PRAGMA temp_store=MEMORY;") }
        try db.execute("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS downloads(
          id TEXT PRIMARY KEY, profile TEXT NOT NULL, name TEXT NOT NULL, source TEXT NOT NULL,
          kind TEXT NOT NULL, state INTEGER NOT NULL, started REAL NOT NULL, path TEXT NOT NULL,
          engine_path TEXT NOT NULL, bookmark BLOB, identity TEXT, available INTEGER NOT NULL, payload BLOB NOT NULL);
        CREATE INDEX IF NOT EXISTS downloads_date ON downloads(available,started DESC,id DESC);
        CREATE INDEX IF NOT EXISTS downloads_profile ON downloads(profile,available,started DESC,id DESC);
        CREATE VIRTUAL TABLE IF NOT EXISTS download_search USING fts5(name,source,content='downloads',content_rowid='rowid',tokenize='unicode61 remove_diacritics 2',prefix='2 3 4');
        CREATE TRIGGER IF NOT EXISTS download_insert AFTER INSERT ON downloads BEGIN
          INSERT INTO download_search(rowid,name,source) VALUES(new.rowid,new.name,new.source); END;
        CREATE TRIGGER IF NOT EXISTS download_delete AFTER DELETE ON downloads BEGIN
          INSERT INTO download_search(download_search,rowid,name,source) VALUES('delete',old.rowid,old.name,old.source); END;
        CREATE TRIGGER IF NOT EXISTS download_update AFTER UPDATE OF name,source ON downloads WHEN old.name != new.name OR old.source != new.source BEGIN
          INSERT INTO download_search(download_search,rowid,name,source) VALUES('delete',old.rowid,old.name,old.source);
          INSERT INTO download_search(rowid,name,source) VALUES(new.rowid,new.name,new.source); END;
        """)
    }
    public func upsert(_ records: [DownloadRecord]) throws {
        try db.execute("BEGIN IMMEDIATE")
        do {
            for record in records {
                let old = try db.statement("SELECT engine_path,path,bookmark,identity FROM downloads WHERE id=?", [.text(record.id)])
                let exists = sqlite3_step(old) == SQLITE_ROW
                var file = DownloadFileReference.forEnginePath(
                    record.path, previousEnginePath: exists ? text(old, 0) : nil,
                    resolved: exists
                        ? DownloadFileReference(
                            path: text(old, 1), bookmark: data(old, 2), identity: optionalText(old, 3)) : nil)
                sqlite3_finalize(old)
                let url = URL(fileURLWithPath: file.path)
                let current = file.path.isEmpty ? nil : Self.identity(url)
                if record.state == .complete, file.identity == nil, let current {
                    file.identity = current
                    file.bookmark = try? url.bookmarkData(
                        options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                }
                let available = file.available(for: record, currentIdentity: current)
                if record.state == .complete, !record.blocked, available,
                    let reference = CFURLCreateFileReferenceURL(nil, url as CFURL, nil)?.takeRetainedValue()
                {
                    liveFiles.setObject(reference as NSURL, forKey: record.id as NSString)
                }
                let name =
                    record.state == .complete && available && !file.path.isEmpty ? url.lastPathComponent : record.name
                var displayed = record; displayed.path = file.path; displayed.name = name
                try db.write(
                    """
                    INSERT INTO downloads(id,profile,name,source,kind,state,started,path,engine_path,bookmark,identity,available,payload)
                    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
                    profile=excluded.profile,name=excluded.name,source=excluded.source,kind=excluded.kind,state=excluded.state,
                    started=excluded.started,path=excluded.path,engine_path=excluded.engine_path,bookmark=excluded.bookmark,
                    identity=excluded.identity,available=excluded.available,payload=excluded.payload
                    """,
                    [
                        .text(record.id), .text(record.profile.uuidString), .text(name), .text(record.source),
                        .text(displayed.kind.rawValue), .integer(Int64(record.state.rawValue)),
                        .number(record.started.timeIntervalSince1970), .text(file.path), .text(record.path),
                        file.bookmark.map(SQLValue.data) ?? .null, file.identity.map(SQLValue.text) ?? .null,
                        .integer(available ? 1 : 0), .data(try JSONEncoder().encode(record)),
                    ])
            }
            try db.execute("COMMIT")
        } catch { try? db.execute("ROLLBACK"); throw error }
    }
    public func remove(_ id: String) throws {
        try db.write("DELETE FROM downloads WHERE id=?", [.text(id)])
        liveFiles.removeObject(forKey: id as NSString)
    }
    func close() {
        liveFiles.removeAllObjects()
        db.close()
    }
    func records(profile: UUID) throws -> [DownloadRecord] {
        try rows("SELECT payload,path,name,identity FROM downloads WHERE profile=?", [.text(profile.uuidString)])
    }
    func remountFiles(_ profile: UUID, directory: URL) throws {
        let directory = directory.resolvingSymlinksInPath()
        guard let device = try FileManager.default.attributesOfItem(atPath: directory.path)[.systemNumber] as? NSNumber
        else { throw SpaceStorageError.unsafePath }
        for record in try records(profile: profile) where record.state == .complete {
            let url = URL(fileURLWithPath: record.path)
            guard url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
                url.path.hasPrefix(directory.path + "/"),
                let old = record.fileIdentity, let current = Self.identity(url), old != current
            else { continue }
            let previousParts = old.split(separator: ":"), currentParts = current.split(separator: ":")
            // The same mounted image retains its inodes; replacement files and external paths keep their old binding.
            guard previousParts.count == 2, currentParts.count == 2, previousParts[1] == currentParts[1],
                currentParts[0] == device.stringValue
            else { continue }
            try db.write(
                "UPDATE downloads SET identity=?,available=1 WHERE id=? AND identity=?",
                [.text(current), .text(record.id), .text(old)])
        }
    }
    func erase(profile: UUID) throws {
        liveFiles.removeAllObjects()
        try db.execute("PRAGMA secure_delete=ON")
        try db.write("DELETE FROM downloads WHERE profile=?", [.text(profile.uuidString)])
        try db.execute("INSERT INTO download_search(download_search) VALUES('rebuild'); VACUUM")
        let checkpoint = try db.statement("PRAGMA wal_checkpoint(TRUNCATE)")
        defer { sqlite3_finalize(checkpoint) }
        guard sqlite3_step(checkpoint) == SQLITE_ROW, sqlite3_column_int(checkpoint, 0) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
    public func search(_ filter: DownloadFilter, before: DownloadRecord? = nil, limit: Int = pageSize, excluding profiles: Set<UUID> = []) throws -> [DownloadRecord] {
        var predicates = ["d.available=1"], values: [SQLValue] = []
        if !profiles.isEmpty {
            predicates.append("d.profile NOT IN (" + profiles.map { _ in "?" }.joined(separator: ",") + ")")
            values += profiles.map { .text($0.uuidString) }
        }
        if let expression = filter.searchExpression {
            predicates.append("d.rowid IN (SELECT rowid FROM download_search WHERE download_search MATCH ?)")
            values.append(.text(expression))
        }
        if filter.mediaOnly { predicates.append("d.kind IN ('image','video','audio')") }
        else { predicates.append("d.id NOT LIKE 'capture:%'") }
        if filter.kind != .all { predicates.append("d.kind=?"); values.append(.text(filter.kind.rawValue)) }
        if let profile = filter.profile { predicates.append("d.profile=?"); values.append(.text(profile.uuidString)) }
        if let state = filter.state { predicates.append("d.state=?"); values.append(.integer(Int64(state.rawValue))) }
        if let before {
            predicates.append("(d.started < ? OR (d.started = ? AND d.id < ?))")
            values += [.number(before.started.timeIntervalSince1970),.number(before.started.timeIntervalSince1970),.text(before.id)]
        }
        values.append(.integer(Int64(max(1, limit))))
        return try rows("SELECT d.payload,d.path,d.name,d.identity FROM downloads d WHERE " + predicates.joined(separator: " AND ") + " ORDER BY d.started DESC,d.id DESC LIMIT ?", values)
    }
    public func recent(excluding profiles: Set<UUID> = []) throws -> [DownloadRecord] {
        let excluded = profiles.isEmpty ? "" : " AND profile NOT IN (" + profiles.map { _ in "?" }.joined(separator: ",") + ")"
        return Array(
            try rows(
                """
                SELECT payload,path,name,identity FROM downloads
                WHERE available=1 AND id NOT LIKE 'capture:%'\(excluded) ORDER BY started DESC,id DESC LIMIT 5
                """, profiles.map { .text($0.uuidString) }
            ).reversed())
    }
    public func record(_ id: String) throws -> DownloadRecord? {
        try rows("SELECT payload,path,name,identity FROM downloads WHERE id=? AND available=1", [.text(id)]).first
    }
    public func directories() throws -> [String] {
        let statement = try db.statement("SELECT DISTINCT path FROM downloads WHERE path != ''"); defer { sqlite3_finalize(statement) }
        var paths = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW { paths.insert(URL(fileURLWithPath: text(statement, 0)).deletingLastPathComponent().path) }
        return paths.sorted()
    }
    public func reconcile() async throws {
        let statement = try db.statement("SELECT id,path,bookmark,identity,payload FROM downloads WHERE state=1")
        var changes: [(String, DownloadFileReference, DownloadRecord)] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let payload = data(statement, 4),
                let record = try? JSONDecoder().decode(DownloadRecord.self, from: payload), !record.blocked
            else { continue }
            let file = DownloadFileReference(
                path: text(statement, 1), bookmark: data(statement, 2), identity: optionalText(statement, 3))
            changes.append((text(statement, 0), file, record))
        }
        sqlite3_finalize(statement)
        for start in stride(from: 0, to: changes.count, by: 128) {
            try Task.checkCancellation()
            try db.execute("BEGIN IMMEDIATE")
            do {
                for (id, file, record) in changes[start..<min(start + 128, changes.count)] {
                    var url = URL(fileURLWithPath: file.path), stale = false
                    // Decide availability from the same observation that chose the path.
                    // A rename between two identity reads must not turn a match into deletion.
                    var current = file.path.isEmpty ? nil : Self.identity(url)
                    if let identity = file.identity, current != identity {
                        if let bookmark = file.bookmark,
                            let resolved = try? URL(
                                resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                relativeTo: nil,
                                bookmarkDataIsStale: &stale), Self.identity(resolved) == identity
                        {
                            url = resolved
                            current = identity
                        } else if let renamed = liveFiles.object(forKey: id as NSString)?.filePathURL,
                            Self.identity(renamed) == identity
                        {
                            url = renamed
                            current = identity
                        }
                    }
                    let available = file.canReconcile(currentIdentity: current)
                    let refreshed =
                        available
                        ? (try? url.bookmarkData(
                            options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil))
                            ?? file.bookmark
                        : file.bookmark
                    var displayed = record; displayed.path = url.path; displayed.name = url.lastPathComponent
                    try db.write(
                        "UPDATE downloads SET path=?,name=?,kind=?,bookmark=?,identity=?,available=? WHERE id=? AND path=?",
                        [
                            .text(url.path), .text(url.lastPathComponent), .text(displayed.kind.rawValue),
                            refreshed.map(SQLValue.data) ?? .null,
                            (file.identity ?? current).map(SQLValue.text) ?? .null, .integer(available ? 1 : 0),
                            .text(id), .text(file.path),
                        ])
                }
                try db.execute("COMMIT")
            } catch { try? db.execute("ROLLBACK"); throw error }
            await Task.yield()
        }
    }

    private func rows(_ sql: String, _ values: [SQLValue]) throws -> [DownloadRecord] {
        let statement = try db.statement(sql, values); defer { sqlite3_finalize(statement) }
        var result: [DownloadRecord] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            if let payload = data(statement, 0) {
                var record = try JSONDecoder().decode(DownloadRecord.self, from: payload)
                record.path = text(statement, 1); record.name = text(statement, 2)
                record.fileIdentity = optionalText(statement, 3)
                result.append(record)
            }
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw db.error }
        return result
    }
    private func text(_ statement: OpaquePointer, _ i: Int32) -> String { optionalText(statement, i) ?? "" }
    private func optionalText(_ statement: OpaquePointer, _ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
    private func data(_ statement: OpaquePointer, _ i: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, i) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
    }
    static func identity(_ url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? NSNumber, let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return "\(device):\(inode)"
    }
}
