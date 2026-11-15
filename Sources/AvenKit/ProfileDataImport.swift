import AvenBridge
import AvenCore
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
        try self.init(database: file, live: live, now: now)
    }
}

extension BrowserCookieImport {
    public init(file: URL, now: Date = Date()) throws {
        try self.init(file: file, live: false, now: now)
    }

    init(file: URL, live: Bool, now: Date = Date()) throws {
        if file.pathExtension.lowercased() == "json" {
            let data = try WorkspaceMigrationError.read(file, maximumSize: Self.maximumJSONSize)
            try self.init(json: data, now: now)
            return
        }
        var read = [Cookie?]()
        let source = try ImportDatabase(file, live: live)
        guard try source.hasTable("moz_cookies") else { throw ProfileDataImportError.unsupportedFormat }
        var version: Int64 = 0
        try source.read("PRAGMA user_version") { version = $0.integer(0) }
        guard Self.geckoVersions.contains(version) else { throw ProfileDataImportError.unsupportedFormat }
        try source.read(
            """
            SELECT host, name, value, path, isSecure, isHttpOnly, sameSite, expiry,
                   originAttributes, isPartitionedAttributeSet, schemeMap
            FROM moz_cookies LIMIT 10001
            """
        ) { row in
            guard read.count < Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
            guard row.text(8) == "", row.integer(9) == 0, row.hasIntegers([4, 5, 6, 7, 9, 10]),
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

extension AvenStore {
    public func importHistory(_ history: BrowserHistoryImport, into profile: UUID) async throws -> ProfileImportSummary
    {
        let engine = try beginProfileImport(profile)
        let owner = engineOwner
        defer { owner.profilesImporting.finish(profile) }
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
        let (imported, skipped, error) = await withCheckedContinuation { continuation in
            engine.importPasswords(file, profile: profile.uuidString) {
                continuation.resume(returning: ($0, $1, $2))
            }
        }
        if let error { throw ProfileDataImportError.engine(error) }
        return ProfileImportSummary(imported: imported, skipped: skipped)
    }

    private func beginProfileImport(_ id: UUID) throws -> AVEngine {
        guard let engine else { throw WorkspaceMigrationError.unavailableWorkspace }
        let owner = engineOwner
        try owner.profilesImporting.begin(
            id, in: owner.workspace, privateSession: isPrivate,
            compatibleEngine: engine.bridgeVersion == AVBridgeVersion)
        return engine
    }
}
