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

    package init(imported: Int, skipped: Int) {
        self.imported = imported
        self.skipped = skipped
    }

    package init(imported: Int, parsed: Int, rejected: Int) {
        self.init(imported: imported, skipped: rejected + parsed - imported)
    }
}

public struct BrowserHistoryImport: Sendable {
    package struct Visit: Sendable {
        package let url: String
        package let title: String
        package let unixMicroseconds: Int64
        // Existing seconds-based stores use this historical conversion as
        // part of the visit identity. The integer bridge keeps exact micros.
        package let time: Double

        package init?(_ address: String, title: String, microseconds: Int64, chromiumDatabase: Bool = false, now: Date)
        {
            let epochOffset: Int64 = chromiumDatabase ? 11_644_473_600_000_000 : 0
            guard microseconds > epochOffset else { return nil }
            let unixMicroseconds = microseconds - epochOffset
            guard Double(unixMicroseconds) / 1_000_000 <= now.timeIntervalSince1970,
                !address.utf8.contains(0), !title.utf8.contains(0),
                address.utf8.count <= 8192, let url = URLComponents(string: address),
                ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
                url.user == nil, url.password == nil, let normalized = url.url
            else { return nil }
            self.url = normalized.absoluteString
            self.title = String(title.prefix(2048))
            self.unixMicroseconds = unixMicroseconds
            self.time = Double(microseconds) / 1_000_000 - (chromiumDatabase ? 11_644_473_600.0 : 0)
        }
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

    package let visits: [Visit]
    public let skipped: Int
    public var count: Int { visits.count }

    package static let maximumJSONSize = 32 * 1024 * 1024
    package static let maximumRows = 100_000

    package init(json data: Data, now: Date) throws {
        var read = [Visit?]()
        try Self.readJSON(data, now: now) { read.append($0) }
        self.init(read)
    }

    package static func readJSON(_ data: Data, now: Date, consume: (Visit?) throws -> Void) throws {
        guard data.count <= Self.maximumJSONSize else { throw WorkspaceMigrationError.oversizedFile }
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
        guard rows.count <= Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
        for row in rows {
            try consume(Visit(row.url, title: row.title ?? "", microseconds: row.time, now: now))
        }
    }

    package init(_ read: [Visit?]) {
        visits = read.compactMap { $0 }
        skipped = read.count - visits.count
    }
}

public struct BrowserCookieImport: Sendable {
    package struct Cookie: Sendable {
        package let host: String
        package let name: String
        package let value: String
        package let path: String
        package let hostOnly: Bool
        package let secure: Bool
        package let httpOnly: Bool
        package let sameSite: Int
        package let expires: Double?
        package let sourceHTTPS: Bool

        package init?(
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
    }

    package let cookies: [Cookie]
    public let skipped: Int
    public var count: Int { cookies.count }

    package static let maximumJSONSize = 16 * 1024 * 1024
    package static let maximumRows = 10_000
    package static let geckoVersions: ClosedRange<Int64> = 13...20

    package init(json data: Data, now: Date) throws {
        guard data.count <= Self.maximumJSONSize else { throw WorkspaceMigrationError.oversizedFile }
        guard let rows = try? JSONDecoder().decode([[String: CookieField]].self, from: data) else {
            throw ProfileDataImportError.unsupportedFormat
        }
        guard rows.count <= Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
        self.init(rows.map { Self.portableCookie($0, now: now) })
    }

    package init(_ read: [Cookie?]) {
        cookies = read.compactMap { $0 }
        skipped = read.count - cookies.count
    }

    package static func geckoCookie(
        host: String, name: String, value: String, path: String,
        secure: Int64, httpOnly: Int64, sameSite: Int64, expiry: Int64, scheme: Int64,
        version: Int64, now: Date
    ) -> Cookie? {
        guard (0...1).contains(secure), (0...1).contains(httpOnly) else { return nil }
        return Cookie(
            domain: host, name: name, value: value, path: path, hostOnly: !host.hasPrefix("."),
            secure: secure == 1, httpOnly: httpOnly == 1, sameSite: sameSite == 256 ? -1 : Int(sameSite),
            expires: Double(expiry) / (version >= 16 ? 1000 : 1), sourceHTTPS: scheme != 1, now: now)
    }

    private static func portableCookie(_ row: [String: CookieField], now: Date) -> Cookie? {
        guard row["partitionKey"] == nil || row["partitionKey"] == .null,
            row["firstPartyDomain"] == nil || row["firstPartyDomain"]?.text == "",
            row["storeId"] == nil || ["0", "firefox-default"].contains(row["storeId"]?.text ?? ""),
            row["partitioned"]?.flag != true, row["isPartitioned"]?.flag != true,
            let domain = row["domain"]?.text, let name = row["name"]?.text,
            let value = row["value"]?.text, let path = row["path"]?.text,
            let hostOnly = row["hostOnly"]?.flag, let secure = row["secure"]?.flag,
            let httpOnly = row["httpOnly"]?.flag,
            let sameSite = ["unspecified": -1, "no_restriction": 0, "lax": 1, "strict": 2][
                row["sameSite"]?.text ?? ""]
        else { return nil }
        let expiry = row["expirationDate"]?.number
        let hasExpiry = expiry != nil || row["expirationDate"]?.flag != nil
        let session = row["session"]?.flag ?? !hasExpiry
        guard session ? !hasExpiry : expiry != nil else { return nil }
        return Cookie(
            domain: domain, name: name, value: value, path: path, hostOnly: hostOnly, secure: secure,
            httpOnly: httpOnly,
            sameSite: sameSite, expires: session ? nil : expiry,
            sourceHTTPS: row["sourceScheme"]?.text != "NonSecure", now: now)
    }

    private enum CookieField: Decodable, Equatable {
        case null, other, string(String), boolean(Bool), numeric(Double)

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if value.decodeNil() {
                self = .null
            } else if let flag = try? value.decode(Bool.self) {
                self = .boolean(flag)
            } else if let text = try? value.decode(String.self) {
                self = .string(text)
            } else {
                do {
                    self = .numeric(try value.decode(Double.self))
                } catch DecodingError.typeMismatch {
                    self = .other
                }
            }
        }

        var text: String? {
            if case .string(let value) = self { return value }
            return nil
        }

        var flag: Bool? {
            if case .boolean(let value) = self { return value }
            return nil
        }

        var number: Double? {
            if case .numeric(let value) = self { return value }
            return nil
        }
    }
}

package struct ProfileImportActivity {
    private var active = Set<UUID>()

    package init() {}

    package func contains(_ profile: UUID) -> Bool { active.contains(profile) }

    package mutating func begin(
        _ profile: UUID, in workspace: Workspace, privateSession: Bool, compatibleEngine: Bool
    ) throws {
        guard !privateSession, compatibleEngine, workspace.profiles.contains(where: { $0.id == profile })
        else { throw WorkspaceMigrationError.unavailableWorkspace }
        guard active.insert(profile).inserted else { throw ProfileDataImportError.alreadyImporting }
    }

    package mutating func finish(_ profile: UUID) {
        active.remove(profile)
    }
}
