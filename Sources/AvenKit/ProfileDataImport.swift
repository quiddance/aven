import AvenBridge
import CoreFoundation
import CSQLite
import Foundation

public enum ProfileDataImportError: LocalizedError {
    case invalidFile, unsupportedFormat, engine(String), alreadyImporting

    public var errorDescription: String? {
        switch self {
        case .invalidFile: "Choose a readable local export or a closed browser’s database backup."
        case .unsupportedFormat: "This file does not match a supported browser export."
        case .engine(let message): message
        case .alreadyImporting: "An import is already running for this profile."
        }
    }
}

public struct ProfileImportSummary: Sendable, Equatable {
    public let imported: Int
    public let skipped: Int
}

public struct BrowserHistoryImport: Sendable {
    struct Visit: Sendable {
        let url: String
        let title: String
        let time: Double

        init?(_ address: String, title: String, microseconds: Int64, epochOffset: Double = 0, now: Date) {
            let seconds = Double(microseconds) / 1_000_000 - epochOffset
            guard seconds > 0, seconds <= now.timeIntervalSince1970,
                address.utf8.count <= 8192, let url = URLComponents(string: address),
                ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
                url.user == nil, url.password == nil, let normalized = url.url
            else { return nil }
            self.url = normalized.absoluteString
            self.title = String(title.prefix(2048))
            self.time = seconds
        }

        var bridgeRow: [String: Any] { ["url": url, "title": title, "time": time] }
    }

    private struct JSONVisit: Decodable {
        let url: String
        let title: String?
        let time: Int64

        private enum CodingKeys: String, CodingKey { case url, title; case time = "time_usec" }
    }

    private struct JSONExport: Decodable {
        struct Metadata: Decodable {
            let dataType: String
            let schemaVersion: Int

            private enum CodingKeys: String, CodingKey {
                case dataType = "data_type"
                case schemaVersion = "schema_version"
            }
        }

        let metadata: Metadata?
        let history: [JSONVisit]?
        let chromeHistory: [JSONVisit]?

        private enum CodingKeys: String, CodingKey {
            case metadata, history
            case chromeHistory = "Browser History"
        }
    }

    let visits: [Visit]
    public let skipped: Int
    public var count: Int { visits.count }

    public init(file: URL, now: Date = Date()) throws {
        try self.init(file: file, live: false, now: now)
    }

    init(file: URL, live: Bool, now: Date = Date()) throws {
        var read = [Visit?]()
        if file.pathExtension.lowercased() == "json" {
            let data = try WorkspaceMigrationError.read(file, maximumSize: 32 * 1024 * 1024)
            guard let export = try? JSONDecoder().decode(JSONExport.self, from: data) else {
                throw ProfileDataImportError.unsupportedFormat
            }
            let rows: [JSONVisit]
            if let chrome = export.chromeHistory {
                rows = chrome
            } else if export.metadata?.dataType == "history", export.metadata?.schemaVersion == 1,
                let safari = export.history
            {
                rows = safari
            } else {
                throw ProfileDataImportError.unsupportedFormat
            }
            guard rows.count <= 100_000 else { throw WorkspaceMigrationError.oversizedFile }
            read = rows.map { Visit($0.url, title: $0.title ?? "", microseconds: $0.time, now: now) }
        } else {
            let source = try ImportDatabase(file, live: live)
            let firefox = try source.hasTable("moz_historyvisits")
            let query =
                firefox
                ? """
                SELECT p.url, p.title, v.visit_date FROM moz_historyvisits v
                JOIN moz_places p ON p.id = v.place_id
                WHERE v.visit_date > 0 AND v.visit_type IN (1, 2, 3, 5, 6, 9)
                ORDER BY v.visit_date DESC LIMIT 100001
                """
                : """
                SELECT u.url, u.title, v.visit_time FROM visits v
                JOIN urls u ON u.id = v.url WHERE v.visit_time > 0 AND u.hidden = 0
                ORDER BY v.visit_time DESC LIMIT 100001
                """
            try source.read(query) { row in
                guard read.count < 100_000 else { throw WorkspaceMigrationError.oversizedFile }
                read.append(
                    Visit(
                        row.text(0) ?? "", title: row.text(1) ?? "", microseconds: row.integer(2),
                        epochOffset: firefox ? 0 : 11_644_473_600, now: now))
            }
        }
        visits = read.compactMap { $0 }
        skipped = read.count - visits.count
    }
}

public struct BrowserCookieImport: Sendable {
    struct Cookie: Sendable {
        let host: String
        let name: String
        let value: String
        let path: String
        let hostOnly: Bool
        let secure: Bool
        let httpOnly: Bool
        let sameSite: Int
        let expires: Double?
        let sourceHTTPS: Bool

        init?(
            domain: String, name: String, value: String, path: String, hostOnly: Bool, secure: Bool,
            httpOnly: Bool, sameSite: Int, expires: Double?, sourceHTTPS: Bool = true, now: Date
        ) {
            let host = String(domain.dropFirst(domain.hasPrefix(".") ? 1 : 0)).lowercased()
            guard !(hostOnly && domain.hasPrefix(".")), !host.isEmpty, host.utf8.count <= 253,
                !host.hasPrefix("."), !host.hasSuffix("."),
                host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
                !name.isEmpty, name.utf8.count + value.utf8.count <= 4096,
                path.hasPrefix("/"), path.utf8.count <= 1024, (-1...2).contains(sameSite),
                [name, value, path].allSatisfy({ $0.utf8.allSatisfy { $0 >= 32 && $0 != 127 } }),
                sameSite != 0 || secure,
                expires.map({ $0.isFinite && $0 > now.timeIntervalSince1970 }) ?? true
            else { return nil }
            self.host = host
            self.name = name
            self.value = value
            self.path = path
            self.hostOnly = hostOnly
            self.secure = secure
            self.httpOnly = httpOnly
            self.sameSite = sameSite
            self.expires = expires
            self.sourceHTTPS = secure || sourceHTTPS
        }

        var bridgeRow: [String: Any] {
            [
                "host": host, "name": name, "value": value, "path": path, "hostOnly": hostOnly, "secure": secure,
                "httpOnly": httpOnly, "sameSite": sameSite, "expires": expires ?? 0, "sourceHTTPS": sourceHTTPS,
            ]
        }
    }

    let cookies: [Cookie]
    public let skipped: Int
    public var count: Int { cookies.count }

    public init(file: URL, now: Date = Date()) throws {
        try self.init(file: file, live: false, now: now)
    }

    init(file: URL, live: Bool, now: Date = Date()) throws {
        var read = [Cookie?]()
        if file.pathExtension.lowercased() == "json" {
            let data = try WorkspaceMigrationError.read(file, maximumSize: 16 * 1024 * 1024)
            guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                throw ProfileDataImportError.unsupportedFormat
            }
            guard rows.count <= 10_000 else { throw WorkspaceMigrationError.oversizedFile }
            read = rows.map { Self.portableCookie($0, now: now) }
        } else {
            let source = try ImportDatabase(file, live: live)
            guard try source.hasTable("moz_cookies") else { throw ProfileDataImportError.unsupportedFormat }
            var version: Int64 = 0
            try source.read("PRAGMA user_version") { version = $0.integer(0) }
            guard (13...20).contains(version) else { throw ProfileDataImportError.unsupportedFormat }
            try source.read(
                """
                SELECT host, name, value, path, isSecure, isHttpOnly, sameSite, expiry,
                       originAttributes, isPartitionedAttributeSet, schemeMap
                FROM moz_cookies LIMIT 10001
                """
            ) { row in
                guard read.count < 10_000 else { throw WorkspaceMigrationError.oversizedFile }
                let secure = row.integer(4)
                let httpOnly = row.integer(5)
                let sameSite = row.integer(6)
                guard row.text(8) == "", row.integer(9) == 0, (0...1).contains(secure), (0...1).contains(httpOnly),
                    row.hasIntegers([4, 5, 6, 7, 9, 10]),
                    let host = row.text(0),
                    let name = row.text(1), let value = row.text(2), let path = row.text(3)
                else { read.append(nil); return }
                let expires = Double(row.integer(7)) / (version >= 16 ? 1000 : 1)
                read.append(
                    Cookie(
                        domain: host, name: name, value: value, path: path, hostOnly: !host.hasPrefix("."),
                        secure: secure == 1, httpOnly: httpOnly == 1,
                        sameSite: sameSite == 256 ? -1 : Int(sameSite), expires: expires,
                        sourceHTTPS: row.integer(10) != 1, now: now))
            }
        }
        cookies = read.compactMap { $0 }
        skipped = read.count - cookies.count
    }

    private static func portableCookie(_ row: [String: Any], now: Date) -> Cookie? {
        func bool(_ key: String) -> Bool? {
            guard let number = row[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }
        guard row["partitionKey"] == nil || row["partitionKey"] is NSNull,
            row["firstPartyDomain"] == nil || row["firstPartyDomain"] as? String == "",
            row["storeId"] == nil || ["0", "firefox-default"].contains(row["storeId"] as? String ?? ""),
            bool("partitioned") != true, bool("isPartitioned") != true,
            let domain = row["domain"] as? String, let name = row["name"] as? String,
            let value = row["value"] as? String, let path = row["path"] as? String,
            let hostOnly = bool("hostOnly"), let secure = bool("secure"), let httpOnly = bool("httpOnly"),
            let sameSite = ["unspecified": -1, "no_restriction": 0, "lax": 1, "strict": 2][
                row["sameSite"] as? String ?? ""]
        else { return nil }
        let expiry = row["expirationDate"] as? NSNumber
        let session = bool("session") ?? (expiry == nil)
        guard session ? expiry == nil : (expiry.map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false) else {
            return nil
        }
        return Cookie(
            domain: domain, name: name, value: value, path: path, hostOnly: hostOnly, secure: secure,
            httpOnly: httpOnly,
            sameSite: sameSite, expires: session ? nil : expiry?.doubleValue,
            sourceHTTPS: (row["sourceScheme"] as? String) != "NonSecure", now: now)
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

    func read(_ query: String, consume: (Row) throws -> Void) throws {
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

extension AvenStore {
    public func importHistory(_ history: BrowserHistoryImport, into profile: UUID) async throws -> ProfileImportSummary
    {
        let engine = try beginProfileImport(profile)
        defer { profilesImporting.remove(profile) }
        let (imported, error) = await withCheckedContinuation { continuation in
            engine.importHistory(history.visits.map(\.bridgeRow), profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, skipped: history.skipped + history.count - imported)
    }

    public func importCookies(_ cookies: BrowserCookieImport, into profile: UUID) async throws -> ProfileImportSummary {
        let engine = try beginProfileImport(profile)
        defer { profilesImporting.remove(profile) }
        let (imported, error) = await withCheckedContinuation { continuation in
            engine.importCookies(cookies.cookies.map(\.bridgeRow), profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, skipped: cookies.skipped + cookies.count - imported)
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
        defer { profilesImporting.remove(profile) }
        let (imported, skipped, error) = await withCheckedContinuation { continuation in
            engine.importPasswords(file, profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1, $2))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, skipped: skipped)
    }

    private func beginProfileImport(_ id: UUID) throws -> AVEngine {
        guard !isPrivate, let engine, engine.bridgeVersion == AVBridgeVersion,
            workspace.profiles.contains(where: { $0.id == id })
        else { throw WorkspaceMigrationError.unavailableWorkspace }
        guard profilesImporting.insert(id).inserted else { throw ProfileDataImportError.alreadyImporting }
        return engine
    }
}
