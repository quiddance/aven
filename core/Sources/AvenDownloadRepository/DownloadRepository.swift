import AvenCore
import AvenSystemSQLite
import Foundation
// WinSQLite also exports the Windows RPC UUID.
// swiftlint:disable:next duplicate_imports
import struct Foundation.UUID

// Create, use, and destroy on one serialized database sequence.
package final class DownloadRepository {
    package enum Failure: Error, Equatable {
        case invalidRecord, sqlite(Int32)
    }

    package enum FileObservation {
        case present(identity: String), missing, unverified
    }

    package struct Entry {
        package let record: DownloadRecord
        package let kind: DownloadKind
        package let currentIdentity: String?

        package init(_ record: DownloadRecord, kind: DownloadKind, currentIdentity: String? = nil) {
            self.record = record
            self.kind = kind
            self.currentIdentity = currentIdentity
        }
    }

    let db: DownloadSQLite
    package static let pageSize = 80

    package init(url: URL) throws {
        let database = try DownloadSQLite(url)
        try database.execute("PRAGMA journal_mode=WAL")
        try database.transaction {
            try database.execute(
                """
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
        db = database
        _ = try migrationIdentity()
    }

    package func drainAndClose() throws { try db.drainAndClose() }
    package func closeUnavailable() throws { try db.closeUnavailable() }

    package func upsert(_ entries: [Entry], in profile: UUID) throws {
        try db.transaction {
            for entry in entries { try upsert(entry, profile: profile) }
        }
    }

    package func remove(guid: UUID, in profile: UUID) throws {
        try db.write(
            "DELETE FROM downloads WHERE id=? AND profile=?",
            [.text(Self.id(profile: profile, guid: guid)), .text(profile.uuidString)])
    }

    // Keep the engine observation separate from the resolved file name. Only
    // native file inspectors receive this reference, never presentation code.
    package func completedReference(id: String, in profile: UUID, started: Date) throws
        -> (engineName: String, enginePath: String, path: String, identity: String)
    {
        guard Self.canonicalID(id, profile: profile) == id, !id.hasPrefix("capture:"),
            let result = try db.first(
                "SELECT payload,engine_path,path,identity FROM downloads WHERE id=? AND profile=?",
                [.text(id), .text(profile.uuidString)],
                map: { row in
                    (
                        try decode(row, at: 0), DownloadSQLite.text(row, 1), DownloadSQLite.text(row, 2),
                        DownloadSQLite.optionalText(row, 3)
                    )
                }),
            let identity = result.3, !identity.isEmpty, result.0.id == id, result.0.profile == profile,
            result.0.state == .complete, !result.0.blocked, result.0.started == started,
            Self.isAbsolutePath(result.1, allowNetwork: true), Self.isAbsolutePath(result.2, allowNetwork: true)
        else { throw Failure.invalidRecord }
        return (result.0.name, result.1, result.2, identity)
    }

    package func reconcileFile(
        guid: UUID, in profile: UUID, at path: String, name: String, kind: DownloadKind?, identity: String?,
        renaming expected: (path: String, started: Date)? = nil
    ) throws {
        guard Self.isSafeText(path), Self.isSafeText(name), kind != .all, Self.isSafeText(identity ?? "")
        else { throw Failure.invalidRecord }
        let key: [DownloadSQLite.Value] = [.text(Self.id(profile: profile, guid: guid)), .text(profile.uuidString)]
        try db.transaction {
            let (file, _) = try completedFile(key, profile: profile, guid: guid)
            // Only the original completed identity can authorize a relocation.
            let matches =
                !path.isEmpty && Self.isAbsolutePath(path, allowNetwork: true) && file.identity != nil
                && file.canReconcile(currentIdentity: identity)
            if let expected {
                let original = try completedReference(
                    id: Self.id(profile: profile, guid: guid), in: profile, started: expected.started)
                // A rename must keep the same parent and file association. A
                // stale observation may neither move nor hide a newer record.
                guard matches, original.path.utf8.elementsEqual(expected.path.utf8),
                    original.identity.utf8.elementsEqual((identity ?? "").utf8),
                    let separator = expected.path.lastIndex(where: { $0 == "/" || $0 == "\\" }),
                    let dot = expected.path[expected.path.index(after: separator)...].lastIndex(of: "."),
                    let newDot = name.lastIndex(of: "."), newDot != name.startIndex,
                    expected.path[dot...].utf8.elementsEqual(name[newDot...].utf8),
                    !name.contains("/"), !name.contains("\\"), !name.contains(":"),
                    (String(expected.path[...separator]) + name).utf8.elementsEqual(path.utf8)
                else { throw Failure.invalidRecord }
            }
            if matches {
                try db.write(
                    "UPDATE downloads SET path=?,name=?,kind=COALESCE(?,kind),available=1 WHERE id=? AND profile=?",
                    [.text(path), .text(name), kind.map { .text($0.rawValue) } ?? .null] + key)
            } else if path == file.path {
                try markUnavailable(key, file: file)
            } else {
                throw Failure.invalidRecord
            }
        }
    }

    package func checkCompletedFile(
        guid: UUID, in profile: UUID, at path: String, observation: FileObservation
    ) throws -> Bool {
        guard Self.isAbsolutePath(path, allowNetwork: true) else { throw Failure.invalidRecord }
        let key: [DownloadSQLite.Value] = [.text(Self.id(profile: profile, guid: guid)), .text(profile.uuidString)]
        let (file, available) = try completedFile(key, profile: profile, guid: guid)
        guard file.path.utf8.elementsEqual(path.utf8), let original = file.identity, !original.isEmpty
        else { throw Failure.invalidRecord }
        guard available else { return false }
        switch observation {
        case .unverified:
            return false
        case .present(let identity):
            guard !identity.isEmpty, Self.isSafeText(identity) else { throw Failure.invalidRecord }
            if original.utf8.elementsEqual(identity.utf8) { return true }
        case .missing:
            break
        }
        try markUnavailable(key, file: file)
        return false
    }

    private func completedFile(_ key: [DownloadSQLite.Value], profile: UUID, guid: UUID) throws
        -> (DownloadFileReference, Bool)
    {
        let stored = try db.first(
            "SELECT path,identity,payload,available FROM downloads WHERE id=? AND profile=?", key
        ) { statement in
            (
                DownloadFileReference(
                    path: DownloadSQLite.text(statement, 0),
                    identity: DownloadSQLite.optionalText(statement, 1)),
                try decode(statement, at: 2), sqlite3_column_int(statement, 3) != 0
            )
        }
        guard let (file, record, available) = stored, record.profile == profile,
            record.id == Self.id(profile: profile, guid: guid), record.state == .complete, !record.blocked
        else { throw Failure.invalidRecord }
        return (file, available)
    }

    private func markUnavailable(_ key: [DownloadSQLite.Value], file: DownloadFileReference) throws {
        try db.write(
            "UPDATE downloads SET available=0 WHERE id=? AND profile=? AND path=? AND identity IS ? AND available=1",
            key + [.text(file.path), file.identity.map(DownloadSQLite.Value.text) ?? .null])
    }

    package func search(_ filter: DownloadFilter, before: DownloadRecord? = nil, limit: Int = pageSize)
        throws -> [DownloadRecord]
    {
        try searchRows(filter, before: before.map { (id: $0.id, started: $0.started) }, limit: limit).map(\.record)
    }

    package func searchRows(
        _ filter: DownloadFilter, before: (id: String, started: Date)?, limit: Int, profiles: Set<UUID>? = nil,
        captures: Bool = true
    ) throws -> [(record: DownloadRecord, kind: DownloadKind)] {
        var predicates = ["d.available=1"]
        var values: [DownloadSQLite.Value] = []
        if let profiles {
            guard profiles.count <= 256 else { throw Failure.invalidRecord }
            guard !profiles.isEmpty else { return [] }
            let ordered = profiles.map(\.uuidString).sorted()
            predicates.append(
                "d.profile IN (" + Array(repeating: "?", count: ordered.count).joined(separator: ",") + ")")
            values += ordered.map(DownloadSQLite.Value.text)
        }
        if let expression = filter.searchExpression {
            predicates.append("d.rowid IN (SELECT rowid FROM download_search WHERE download_search MATCH ?)")
            values.append(.text(expression))
        }
        if filter.mediaOnly {
            predicates.append("d.kind IN ('image','video','audio')")
        }
        if !filter.mediaOnly || !captures {
            predicates.append("d.id NOT LIKE 'capture:%'")
        }
        if filter.kind != .all {
            predicates.append("d.kind=?")
            values.append(.text(filter.kind.rawValue))
        }
        if let profile = filter.profile {
            predicates.append("d.profile=?")
            values.append(.text(profile.uuidString))
        }
        if let state = filter.state {
            predicates.append("d.state=?")
            values.append(.integer(Int64(state.rawValue)))
        }
        if let before {
            let started = before.started.timeIntervalSince1970
            guard started.isFinite else { throw Failure.invalidRecord }
            predicates.append("(d.started < ? OR (d.started = ? AND d.id < ?))")
            values += [.number(started), .number(started), .text(before.id)]
        }
        values.append(.integer(Int64(max(1, min(limit, Self.pageSize)))))
        let query =
            "SELECT d.payload,d.path,d.name,d.identity,d.kind FROM downloads d WHERE "
            + predicates.joined(separator: " AND ") + " ORDER BY d.started DESC,d.id DESC LIMIT ?"
        return try db.rows(query, values) { row in
            guard let kind = DownloadKind(rawValue: DownloadSQLite.text(row, 4)) else { throw Failure.invalidRecord }
            return (try projectedRecord(row), kind)
        }
    }

    package func record(guid: UUID, in profile: UUID) throws -> DownloadRecord? {
        try db.first(
            "SELECT payload,path,name,identity FROM downloads WHERE id=? AND profile=? AND available=1",
            [.text(Self.id(profile: profile, guid: guid)), .text(profile.uuidString)], map: projectedRecord)
    }

    package func record(id: String, in profile: UUID, includeUnavailable: Bool = false) throws -> DownloadRecord? {
        guard Self.canonicalID(id, profile: profile) == id else { throw Failure.invalidRecord }
        return try db.first(
            "SELECT payload,path,name,identity FROM downloads WHERE id=? AND profile=?"
                + (includeUnavailable ? "" : " AND available=1"),
            [.text(id), .text(profile.uuidString)], map: projectedRecord)
    }

    package func remove(id: String, in profile: UUID) throws {
        guard Self.canonicalID(id, profile: profile) == id else { throw Failure.invalidRecord }
        try db.transaction {
            if let current = try record(id: id, in: profile, includeUnavailable: true), !current.canHide {
                throw Failure.invalidRecord
            }
            try db.write("DELETE FROM downloads WHERE id=? AND profile=?", [.text(id), .text(profile.uuidString)])
        }
    }

    package func checkLibraryFile(id: String, in profile: UUID, at path: String, observation: FileObservation) throws
        -> Bool
    {
        guard let record = try record(id: id, in: profile), record.state == .complete, !record.blocked,
            record.path.utf8.elementsEqual(path.utf8), Self.isAbsolutePath(path, allowNetwork: true),
            let original = record.fileIdentity, !original.isEmpty
        else { throw Failure.invalidRecord }
        switch observation {
        case .unverified: return false
        case .present(let identity):
            guard !identity.isEmpty, Self.isSafeText(identity) else { throw Failure.invalidRecord }
            if original.utf8.elementsEqual(identity.utf8) { return true }
        case .missing: break
        }
        try markUnavailable(
            [.text(id), .text(profile.uuidString)], file: DownloadFileReference(path: path, identity: original))
        return false
    }

    private func upsert(_ entry: Entry, profile: UUID) throws {
        var record = entry.record
        guard record.profile == profile, let id = Self.canonicalID(record.id, profile: profile),
            record.started.timeIntervalSince1970.isFinite, entry.kind != .all,
            Self.isSafeText(record.name), Self.isSafeText(record.source), Self.isSafeText(record.mime),
            record.path.isEmpty || Self.isAbsolutePath(record.path, allowNetwork: true),
            Self.isSafeText(entry.currentIdentity ?? ""),
            entry.currentIdentity == nil
                || (record.state == .complete && !record.blocked && !record.path.isEmpty
                    && entry.currentIdentity?.isEmpty == false)
        else { throw Failure.invalidRecord }
        guard
            !id.hasPrefix("capture:")
                || (record.state == .complete && !record.blocked && entry.kind == .image
                    && entry.currentIdentity != nil)
        else { throw Failure.invalidRecord }
        record.id = id
        record.fileIdentity = nil
        let current = try db.first(
            "SELECT profile,engine_path,path,name,kind,identity,available,payload FROM downloads WHERE id=?",
            [.text(id)]
        ) { statement in
            (
                profile: DownloadSQLite.text(statement, 0), enginePath: DownloadSQLite.text(statement, 1),
                path: DownloadSQLite.text(statement, 2), name: DownloadSQLite.text(statement, 3),
                kind: DownloadSQLite.text(statement, 4), identity: DownloadSQLite.optionalText(statement, 5),
                available: sqlite3_column_int(statement, 6) != 0, record: try decode(statement, at: 7)
            )
        }
        if let current {
            guard current.profile == profile.uuidString, current.record.profile == profile else {
                throw Failure.invalidRecord
            }
            guard current.record.id == id, current.record.started == record.started else {
                throw Failure.invalidRecord
            }
            if current.record.state == .complete || current.record.state == .cancelled {
                guard record.state == current.record.state else { return }
            }
        }
        record.blocked = record.blocked || current?.record.blocked == true
        var file = DownloadFileReference.forEnginePath(
            record.path, previousEnginePath: current?.enginePath,
            resolved: current.map { DownloadFileReference(path: $0.path, identity: $0.identity) })
        if let identity = current?.identity { file.identity = identity }
        if file.identity == nil { file.identity = entry.currentIdentity }
        let relocated = !file.path.utf8.elementsEqual(record.path.utf8)
        let available: Bool
        if record.state == .complete && !record.blocked, let current,
            relocated || (current.identity != nil && !current.available)
        {
            // A repeated engine snapshot cannot undo a file check that already failed.
            available = current.available
        } else {
            available = file.available(for: record, currentIdentity: entry.currentIdentity)
        }
        let name = relocated ? (current?.name ?? record.name) : record.name
        let kind = relocated ? (current?.kind ?? entry.kind.rawValue) : entry.kind.rawValue
        try db.write(
            """
            INSERT INTO downloads(id,profile,name,source,kind,state,started,path,engine_path,bookmark,identity,available,payload)
            VALUES(?,?,?,?,?,?,?,?,?,NULL,?,?,?) ON CONFLICT(id) DO UPDATE SET
            name=excluded.name,source=excluded.source,kind=excluded.kind,state=excluded.state,
            started=excluded.started,path=excluded.path,engine_path=excluded.engine_path,
            identity=excluded.identity,available=excluded.available,payload=excluded.payload
            """,
            [
                .text(id), .text(profile.uuidString), .text(name), .text(record.source), .text(kind),
                .integer(Int64(record.state.rawValue)), .number(record.started.timeIntervalSince1970), .text(file.path),
                .text(record.path), file.identity.map(DownloadSQLite.Value.text) ?? .null,
                .integer(available ? 1 : 0), .data(try JSONEncoder().encode(record)),
            ])
    }

    private func decode(_ statement: OpaquePointer, at column: Int32) throws -> DownloadRecord {
        guard let value = sqlite3_column_blob(statement, column) else { throw Failure.invalidRecord }
        return try JSONDecoder().decode(
            DownloadRecord.self, from: Data(bytes: value, count: Int(sqlite3_column_bytes(statement, column))))
    }

    private func projectedRecord(_ statement: OpaquePointer) throws -> DownloadRecord {
        var record = try decode(statement, at: 0)
        record.path = DownloadSQLite.text(statement, 1)
        record.name = DownloadSQLite.text(statement, 2)
        record.fileIdentity = DownloadSQLite.optionalText(statement, 3)
        return record
    }

    private static func id(profile: UUID, guid: UUID) -> String { profile.uuidString + ":" + guid.uuidString }

    private static func canonicalID(_ value: String, profile: UUID) -> String? {
        if value.hasPrefix("capture:"), let capture = UUID(uuidString: String(value.dropFirst(8))) {
            return "capture:" + capture.uuidString
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 1, let guid = UUID(uuidString: value) { return id(profile: profile, guid: guid) }
        guard parts.count == 2, UUID(uuidString: String(parts[0])) == profile,
            let guid = UUID(uuidString: String(parts[1]))
        else { return nil }
        return id(profile: profile, guid: guid)
    }

    private static func isSafeText(_ text: String) -> Bool { !text.utf8.contains(0) }

    package static func isAbsolutePath(_ path: String, allowNetwork: Bool = false) -> Bool {
        guard isSafeText(path) else { return false }
        #if os(Windows)
            if allowNetwork && path.hasPrefix("\\\\") {
                let parts = path.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false)
                return parts.count >= 3
                    && parts.allSatisfy {
                        !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasSuffix(".") && !$0.hasSuffix(" ")
                            && !$0.unicodeScalars.contains { $0.value < 32 || ":<>\"/|?*".unicodeScalars.contains($0) }
                    }
            }
            let prefix = Array(path.utf8.prefix(3))
            guard prefix.count == 3, (65...90).contains(prefix[0]) || (97...122).contains(prefix[0]),
                prefix[1] == 58, prefix[2] == 47 || prefix[2] == 92
            else { return false }
            let components = path.dropFirst(3).split { $0 == "/" || $0 == "\\" }
        #else
            guard path.hasPrefix("/") else { return false }
            let components = path.split(separator: "/")
        #endif
        return !components.isEmpty && !components.contains { $0 == "." || $0 == ".." }
    }
}
