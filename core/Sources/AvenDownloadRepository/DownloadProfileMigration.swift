import Foundation

extension DownloadRepository {
    package struct FileRebinding {
        package let sourcePath: String
        package let sourceIdentity: String
        package let destinationPath: String
        package let destinationIdentity: String

        package init(sourcePath: String, sourceIdentity: String, destinationPath: String, destinationIdentity: String) {
            self.sourcePath = sourcePath
            self.sourceIdentity = sourceIdentity
            self.destinationPath = destinationPath
            self.destinationIdentity = destinationIdentity
        }
    }

    private struct MigrationReceipt: Codable, Equatable {
        let id: UUID
        let sourceIdentity: UUID
        let source: [[DownloadSQLite.Value]]
        let destination: [[DownloadSQLite.Value]]
        let retired: Bool
        var destinationIdentity: UUID?
        var originalDestination: [[DownloadSQLite.Value]]?
    }

    private static let migrationColumns =
        "id,profile,name,source,kind,state,started,path,engine_path,bookmark,identity,available,payload"

    package func copyProfile(
        _ profile: UUID, to destination: DownloadRepository, sourceRoot: String, destinationRoot: String,
        rebindings: [FileRebinding]
    ) throws {
        guard self !== destination, try db.isDistinctFile(from: destination.db) else {
            throw Failure.invalidRecord
        }
        let bindings = try Self.fileBindings(rebindings, sourceRoot: sourceRoot, destinationRoot: destinationRoot)
        try destination.db.execute("PRAGMA synchronous=FULL")
        try db.transaction {
            let identity = try migrationIdentity()
            let source = try migrationRows(profile)
            let copied = try source.map { try Self.rebound($0, using: bindings) }
            try destination.db.transaction {
                let destinationIdentity = try destination.migrationIdentity()
                try destination.createMigrationReceipts()
                let previous = try destination.migrationReceipt(profile).flatMap { $0.retired ? nil : $0 }
                let existing = try destination.migrationRows(profile)
                let original = previous.map { $0.originalDestination ?? [] } ?? existing
                let rebound = try original.map { try Self.rebound($0, using: bindings) }
                let indexed = try (rebound + copied).map { row -> (key: Data, row: [DownloadSQLite.Value]) in
                    guard case .text(let id) = row[0] else { throw Failure.invalidRecord }
                    return (Data(id.utf8), row)
                }
                var merged: [Data: [DownloadSQLite.Value]] = [:]
                for (key, row) in indexed {
                    guard merged[key] == nil || merged[key] == row else { throw Failure.invalidRecord }
                    merged[key] = row
                }
                let expected = merged.sorted { $0.key.lexicographicallyPrecedes($1.key) }.map(\.value)
                if let previous {
                    guard previous.sourceIdentity == identity, previous.source == source,
                        previous.destination == expected, existing == expected,
                        previous.destinationIdentity == nil || previous.destinationIdentity == destinationIdentity
                    else {
                        throw Failure.invalidRecord
                    }
                    try destination.db.execute(
                        "INSERT INTO download_search(download_search,rank) VALUES('integrity-check',1)")
                    return
                }
                for (row, updated) in zip(original, rebound) where row != updated {
                    try destination.db.write(
                        "UPDATE downloads SET path=?,engine_path=?,identity=?,payload=? WHERE id=? AND profile=?",
                        [updated[7], updated[8], updated[10], updated[12], updated[0], updated[1]])
                }
                let existingIDs = Set(indexed.prefix(rebound.count).map(\.key))
                for (key, row) in indexed.dropFirst(rebound.count) where !existingIDs.contains(key) {
                    try destination.db.write(
                        "INSERT INTO downloads(\(Self.migrationColumns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", row)
                }
                guard try destination.migrationRows(profile) == expected else { throw Failure.invalidRecord }
                try destination.db.execute(
                    "INSERT INTO download_search(download_search,rank) VALUES('integrity-check',1)")
                let receipt = MigrationReceipt(
                    id: UUID(), sourceIdentity: identity, source: source, destination: expected, retired: false,
                    destinationIdentity: destinationIdentity, originalDestination: original)
                try destination.db.write(
                    "INSERT INTO profile_migration_receipts(profile,payload) VALUES(?,?) "
                        + "ON CONFLICT(profile) DO UPDATE SET payload=excluded.payload",
                    [.text(profile.uuidString), .data(try JSONEncoder().encode(receipt))])
            }
            try destination.db.checkpoint()
        }
    }

    package func rebindCopiedProfile(
        _ profile: UUID, to destination: DownloadRepository, sourceRoot: String, destinationRoot: String,
        rebindings: [FileRebinding]
    ) throws {
        guard self !== destination, try db.isDistinctFile(from: destination.db) else { throw Failure.invalidRecord }
        let bindings = try Self.fileBindings(rebindings, sourceRoot: sourceRoot, destinationRoot: destinationRoot)
        try destination.db.execute("PRAGMA synchronous=FULL")
        try db.transaction {
            let sourceIdentity = try migrationIdentity()
            let source = try migrationRows(nil)
            let expected = try source.map { row in
                row[1] == .text(profile.uuidString) ? try Self.rebound(row, using: bindings) : row
            }
            try destination.db.transaction {
                try destination.db.execute(
                    "CREATE TABLE IF NOT EXISTS profile_rebinding_receipts(profile TEXT PRIMARY KEY,payload BLOB NOT NULL)"
                )
                let previous = try destination.db.first(
                    "SELECT payload FROM profile_rebinding_receipts WHERE profile=?", [.text(profile.uuidString)]
                ) { statement in
                    guard case .data(let data) = try DownloadSQLite.values(statement)[0] else {
                        throw Failure.invalidRecord
                    }
                    return try JSONDecoder().decode(MigrationReceipt.self, from: data)
                }
                if let previous {
                    guard previous.sourceIdentity == sourceIdentity, previous.source == source,
                        previous.destination == expected,
                        previous.destinationIdentity == (try destination.migrationIdentity()),
                        try destination.migrationRows(nil) == expected
                    else { throw Failure.invalidRecord }
                    try destination.db.execute(
                        "INSERT INTO download_search(download_search,rank) VALUES('integrity-check',1)")
                    return
                }
                guard try destination.migrationIdentity() == sourceIdentity,
                    try destination.migrationRows(nil) == source
                else { throw Failure.invalidRecord }
                for (original, row) in zip(source, expected) where original != row {
                    try destination.db.write(
                        "UPDATE downloads SET path=?,engine_path=?,identity=?,payload=? WHERE id=? AND profile=?",
                        [row[7], row[8], row[10], row[12], row[0], row[1]])
                }
                guard try destination.migrationRows(nil) == expected else { throw Failure.invalidRecord }
                try destination.db.execute(
                    "INSERT INTO download_search(download_search,rank) VALUES('integrity-check',1)")
                let destinationIdentity = UUID()
                try destination.db.write(
                    "UPDATE repository_identity SET value=? WHERE id=1", [.text(destinationIdentity.uuidString)])
                let receipt = MigrationReceipt(
                    id: UUID(), sourceIdentity: sourceIdentity, source: source, destination: expected, retired: false,
                    destinationIdentity: destinationIdentity)
                try destination.db.write(
                    "INSERT INTO profile_rebinding_receipts(profile,payload) VALUES(?,?)",
                    [.text(profile.uuidString), .data(try JSONEncoder().encode(receipt))])
            }
            try destination.db.checkpoint()
        }
    }

    package func retireProfile(_ profile: UUID, copiedTo destination: DownloadRepository) throws {
        guard self !== destination else { throw Failure.invalidRecord }
        try db.execute("PRAGMA synchronous=FULL")
        try destination.db.execute("PRAGMA synchronous=FULL")
        // Receipt and both snapshots stay locked until the exact source rows are retired.
        try destination.db.transaction {
            guard let receipt = try destination.migrationReceipt(profile) else {
                try db.transaction {
                    guard try migrationRows(profile).isEmpty else { throw Failure.invalidRecord }
                }
                return
            }
            if receipt.retired {
                try db.transaction {
                    guard try migrationIdentity() == receipt.sourceIdentity, try migrationRows(profile).isEmpty else {
                        throw Failure.invalidRecord
                    }
                }
                return
            }
            let destinationIdentity = try destination.migrationIdentity()
            guard try destination.migrationRows(profile) == receipt.destination,
                receipt.destinationIdentity == nil || receipt.destinationIdentity == destinationIdentity
            else { throw Failure.invalidRecord }
            try db.execute("PRAGMA secure_delete=ON")
            try db.transaction {
                guard try migrationIdentity() == receipt.sourceIdentity else { throw Failure.invalidRecord }
                let source = try migrationRows(profile)
                try db.execute(
                    "CREATE TABLE IF NOT EXISTS profile_migration_retirements(profile TEXT PRIMARY KEY,receipt TEXT NOT NULL)"
                )
                let retired = try db.first(
                    "SELECT receipt FROM profile_migration_retirements WHERE profile=?", [.text(profile.uuidString)],
                    map: { DownloadSQLite.text($0, 0) })
                guard source == receipt.source || (source.isEmpty && retired == receipt.id.uuidString) else {
                    throw Failure.invalidRecord
                }
                try db.write("DELETE FROM downloads WHERE profile=?", [.text(profile.uuidString)])
                try db.write(
                    "INSERT INTO profile_migration_retirements(profile,receipt) VALUES(?,?) "
                        + "ON CONFLICT(profile) DO UPDATE SET receipt=excluded.receipt",
                    [.text(profile.uuidString), .text(receipt.id.uuidString)])
                try db.execute("INSERT INTO download_search(download_search) VALUES('rebuild')")
            }
            try db.execute("VACUUM")
            try db.checkpoint()
            let completed = MigrationReceipt(
                id: receipt.id, sourceIdentity: receipt.sourceIdentity, source: [], destination: [], retired: true)
            try destination.db.write(
                "UPDATE profile_migration_receipts SET payload=? WHERE profile=?",
                [.data(try JSONEncoder().encode(completed)), .text(profile.uuidString)])
        }
    }

    func migrationIdentity() throws -> UUID {
        try db.execute(
            "CREATE TABLE IF NOT EXISTS repository_identity(id INTEGER PRIMARY KEY CHECK(id=1),value TEXT NOT NULL)")
        try db.write("INSERT OR IGNORE INTO repository_identity(id,value) VALUES(1,?)", [.text(UUID().uuidString)])
        guard
            let text = try db.first(
                "SELECT value FROM repository_identity WHERE id=1", [],
                map: {
                    DownloadSQLite.text($0, 0)
                }), let identity = UUID(uuidString: text)
        else { throw Failure.invalidRecord }
        return identity
    }

    private func createMigrationReceipts() throws {
        try db.execute(
            "CREATE TABLE IF NOT EXISTS profile_migration_receipts(profile TEXT PRIMARY KEY,payload BLOB NOT NULL)")
    }

    private func migrationReceipt(_ profile: UUID) throws -> MigrationReceipt? {
        try createMigrationReceipts()
        return try db.first(
            "SELECT payload FROM profile_migration_receipts WHERE profile=?", [.text(profile.uuidString)]
        ) { statement in
            guard case .data(let data) = try DownloadSQLite.values(statement)[0] else { throw Failure.invalidRecord }
            return try JSONDecoder().decode(MigrationReceipt.self, from: data)
        }
    }

    private func migrationRows(_ profile: UUID?) throws -> [[DownloadSQLite.Value]] {
        try db.rows(
            "SELECT \(Self.migrationColumns) FROM downloads" + (profile == nil ? "" : " WHERE profile=?")
                + " ORDER BY id COLLATE BINARY",
            profile.map { [.text($0.uuidString)] } ?? [], map: DownloadSQLite.values)
    }

    private static func fileBindings(
        _ rebindings: [FileRebinding], sourceRoot: String, destinationRoot: String
    ) throws -> [Data: FileRebinding] {
        guard isAbsolutePath(sourceRoot), isAbsolutePath(destinationRoot) else { throw Failure.invalidRecord }
        var bindings: [Data: FileRebinding] = [:]
        for binding in rebindings {
            guard !binding.sourceIdentity.isEmpty, !binding.destinationIdentity.isEmpty,
                !binding.sourceIdentity.utf8.contains(0), !binding.destinationIdentity.utf8.contains(0),
                let relative = relativePath(binding.sourcePath, in: sourceRoot),
                let target = relativePath(binding.destinationPath, in: destinationRoot),
                relative.utf8.elementsEqual(target.utf8),
                bindings.updateValue(binding, forKey: Data(binding.sourcePath.utf8)) == nil
            else { throw Failure.invalidRecord }
        }
        return bindings
    }

    private static func relativePath(_ path: String, in root: String) -> String? {
        guard isAbsolutePath(path) else { return nil }
        var prefix = root
        while prefix.last == "/" || prefix.last == "\\" { prefix.removeLast() }
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        let suffix = path.dropFirst(prefix.count)
        guard suffix.first == "/" || suffix.first == "\\", suffix.count > 1 else { return nil }
        return String(suffix.dropFirst())
    }

    private static func rebound(_ original: [DownloadSQLite.Value], using bindings: [Data: FileRebinding]) throws
        -> [DownloadSQLite.Value]
    {
        guard case .text(let path) = original[7], case .text(let identity) = original[10],
            let binding = bindings[Data(path.utf8)], identity.utf8.elementsEqual(binding.sourceIdentity.utf8)
        else { return original }
        var row = original
        row[7] = .text(binding.destinationPath)
        row[10] = .text(binding.destinationIdentity)
        if row[8] == .text(path), !path.utf8.elementsEqual(binding.destinationPath.utf8) {
            row[8] = .text(binding.destinationPath)
            guard case .data(let data) = row[12],
                var payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let enginePath = payload["path"] as? String, enginePath.utf8.elementsEqual(path.utf8)
            else { throw Failure.invalidRecord }
            payload["path"] = binding.destinationPath
            row[12] = .data(try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
        }
        return row
    }
}
