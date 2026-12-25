import AvenBridge
import AvenCore
import CSQLite
import Foundation

public typealias ProfileDataImportError = AvenCore.ProfileDataImportError
public typealias ProfileImportSummary = AvenCore.ProfileImportSummary
public typealias BrowserHistoryImport = AvenCore.BrowserHistoryImport
public typealias BrowserCookieImport = AvenCore.BrowserCookieImport

extension BrowserHistoryImport {
    public init(file: URL, now: Date = Date()) throws {
        try self.init(file: file, live: false, now: now)
    }

    init(file: URL, live: Bool, now: Date = Date()) throws {
        if file.pathExtension.lowercased() == "json" {
            let data = try WorkspaceMigrationError.read(file, maximumSize: Self.maximumJSONSize)
            try self.init(json: data, now: now)
            return
        }
        var read = [Visit?]()
        let source = try ImportDatabase(file, live: live)
        let firefox = try source.hasTable("moz_historyvisits")
        try source.read(Self.databaseQuery(gecko: firefox, newestFirst: true)) { row in
            guard read.count < Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
            read.append(
                Visit(
                    row.text(0) ?? "", title: row.text(1) ?? "", microseconds: row.integer(2),
                    chromiumDatabase: !firefox, now: now))
        }
        self.init(read)
    }
}

extension BrowserCookieImport {
    public init(file: URL, now: Date = Date()) throws {
        try self.init(file: file, live: false, now: now)
    }

    init(file: URL, live: Bool, now: Date = Date(), geckoContext: Int? = nil) throws {
        guard (0...1_000_000).contains(geckoContext ?? 0) else { throw ProfileDataImportError.invalidFile }
        if file.pathExtension.lowercased() == "json" {
            let data = try WorkspaceMigrationError.read(file, maximumSize: Self.maximumJSONSize)
            try self.init(json: data, now: now)
            return
        }
        var read = [Cookie?]()
        let attributes = (geckoContext ?? 0) == 0 ? "" : "^userContextId=\(geckoContext ?? 0)"
        let contextFilter = geckoContext == nil ? "" : "WHERE originAttributes = '\(attributes)'"
        let source = try ImportDatabase(file, live: live)
        guard try source.hasTable("moz_cookies") else { throw ProfileDataImportError.unsupportedFormat }
        var version: Int64 = 0
        try source.read("PRAGMA user_version") { version = $0.integer(0) }
        guard Self.geckoVersions.contains(version) else { throw ProfileDataImportError.unsupportedFormat }
        try source.read(
            """
            SELECT host, name, value, path, isSecure, isHttpOnly, sameSite, expiry,
                   originAttributes, isPartitionedAttributeSet, schemeMap
            FROM moz_cookies \(contextFilter) LIMIT 10001
            """
        ) { row in
            guard read.count < Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
            guard row.text(8) == attributes, row.integer(9) == 0, row.hasIntegers([4, 5, 6, 7, 9, 10]),
                let host = row.text(0), let name = row.text(1), let value = row.text(2), let path = row.text(3)
            else { read.append(nil); return }
            read.append(
                Self.geckoCookie(
                    host: host, name: name, value: value, path: path,
                    secure: row.integer(4), httpOnly: row.integer(5), sameSite: row.integer(6),
                    expiry: row.integer(7), scheme: row.integer(10), version: version, now: now))
        }
        self.init(read)
    }
}

extension BrowserHistoryImport.Visit {
    var bridgeRow: [String: Any] { ["url": url, "title": title, "time": time] }
}

extension BrowserCookieImport.Cookie {
    var bridgeRow: [String: Any] {
        [
            "host": host, "name": name, "value": value, "path": path, "hostOnly": hostOnly, "secure": secure,
            "httpOnly": httpOnly, "sameSite": sameSite, "expires": expires ?? 0, "sourceHTTPS": sourceHTTPS,
        ]
    }
}

final class ImportDatabase {
    struct Row {
        let statement: OpaquePointer

        func text(_ column: Int32) -> String? {
            guard sqlite3_column_type(statement, column) == SQLITE_TEXT,
                let bytes = sqlite3_column_text(statement, column)
            else { return nil }
            let count = Int(sqlite3_column_bytes(statement, column))
            guard count <= 32_768 else { return nil }
            return String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8)
        }

        func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        func blob(_ column: Int32) -> Data? {
            guard sqlite3_column_type(statement, column) == SQLITE_BLOB else { return nil }
            let count = Int(sqlite3_column_bytes(statement, column))
            guard count <= 32_768 else { return nil }
            guard count > 0 else { return Data() }
            guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
            return Data(bytes: bytes, count: count)
        }

        func hasIntegers(_ columns: [Int32]) -> Bool {
            columns.allSatisfy { sqlite3_column_type(statement, $0) == SQLITE_INTEGER }
        }
    }

    private let database: OpaquePointer

    init(_ file: URL, live: Bool = false) throws {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard file.isFileURL, info.isRegularFile == true, let size = info.fileSize else {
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

    func hasTable(_ name: String) throws -> Bool {
        var found = false
        try read("SELECT name FROM sqlite_schema WHERE type = 'table'") { found = found || $0.text(0) == name }
        return found
    }

    func read(_ query: String, parameters: [String] = [], consume: (Row) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v3(database, query, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, nil) == SQLITE_OK,
            let statement
        else { throw ProfileDataImportError.unsupportedFormat }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_parameter_count(statement) == Int32(parameters.count) else {
            throw ProfileDataImportError.invalidFile
        }
        for (index, value) in parameters.enumerated() {
            let status = value.withCString {
                sqlite3_bind_text(
                    statement, Int32(index + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard status == SQLITE_OK else { throw ProfileDataImportError.invalidFile }
        }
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

extension AvenStore {
    public func importHistory(_ history: BrowserHistoryImport, into profile: UUID) async throws -> ProfileImportSummary
    {
        let engine = try beginProfileImport(profile)
        let owner = engineOwner
        defer { owner.profilesImporting.finish(profile) }
        if usesProfileData(profile), engine.supportsAvenProfileData == true {
            let allowed = await withCheckedContinuation { continuation in
                engine.profileSettings(profile.uuidString, changes: [:]) { snapshot, failure in
                    continuation.resume(returning: failure == nil && snapshot?["saveHistory"] as? Bool == true)
                }
            }
            guard allowed, usesProfileData(profile) else { throw WorkspaceMigrationError.unavailableWorkspace }
            let batch = try await Task.detached { try ProfileHistory.HistoryImport(history) }.value
            guard usesProfileData(profile) else { throw WorkspaceMigrationError.unavailableWorkspace }
            return try await localProfiles.history.importHistory(batch, profile: profile)
        }
        let (imported, error) = await withCheckedContinuation { continuation in
            engine.importHistory(history.visits.map(\.bridgeRow), profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, parsed: history.count, rejected: history.skipped)
    }

    public func importCookies(_ cookies: BrowserCookieImport, into profile: UUID) async throws -> ProfileImportSummary {
        let engine = try beginProfileImport(profile)
        let owner = engineOwner
        defer { owner.profilesImporting.finish(profile) }
        let (imported, error) = await withCheckedContinuation { continuation in
            engine.importCookies(cookies.cookies.map(\.bridgeRow), profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, parsed: cookies.count, rejected: cookies.skipped)
    }

    public func importPasswords(_ file: URL, into profile: UUID) async throws -> ProfileImportSummary {
        guard file.isFileURL, file.pathExtension.lowercased() == "csv" else {
            throw ProfileDataImportError.unsupportedFormat
        }
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ProfileDataImportError.invalidFile
        }
        let engine = try beginProfileImport(profile)
        let owner = engineOwner
        defer { owner.profilesImporting.finish(profile) }
        if usesProfileData(profile), engine.supportsAvenProfileData == true {
            let policy = try await fillPolicy(profile)
            let result = try await localProfiles.vault.importLogins(file: file, profile: profile, policy: policy)
            localProfiles.vaultRevision = UUID()
            return result
        }
        let (imported, skipped, error) = await withCheckedContinuation { continuation in
            engine.importPasswords(file, profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1, $2))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, skipped: skipped)
    }

    func importPasswords(_ passwords: ArcPasswordImport, into profile: UUID) async throws -> ProfileImportSummary {
        let engine = try beginProfileImport(profile)
        let owner = engineOwner
        defer { owner.profilesImporting.finish(profile) }
        if usesProfileData(profile), engine.supportsAvenProfileData == true {
            let policy = try await fillPolicy(profile)
            let result = try await localProfiles.vault.importLogins(passwords.batches, profile: profile, policy: policy)
            localProfiles.vaultRevision = UUID()
            return ProfileImportSummary(imported: result.imported, parsed: passwords.count, rejected: passwords.skipped)
        }
        var imported = 0
        for batch in passwords.batches {
            let result = try await ArcPasswordImport.withAnonymousCSV(batch) { file in
                await withCheckedContinuation { continuation in
                    engine.importPasswords(file, profile: profile.uuidString) {
                        continuation.resume(returning: ($0, $1, $2))
                    }
                }
            }
            if let error = result.2 { throw ProfileDataImportError.engine(error) }
            imported += result.0
        }
        return ProfileImportSummary(imported: imported, parsed: passwords.count, rejected: passwords.skipped)
    }

    func beginProfileImport(_ id: UUID) throws -> AVEngine {
        guard isProfileAccessible(id), let engine else { throw WorkspaceMigrationError.unavailableWorkspace }
        let owner = engineOwner
        try owner.profilesImporting.begin(
            id, in: owner.workspace, privateSession: isPrivate,
            compatibleEngine: engine.bridgeVersion == AVBridgeVersion)
        return engine
    }
}
