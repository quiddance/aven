#if canImport(SQLite3) && canImport(ObjectiveC)
    import Foundation

    extension BrowserCookieImport {
        package init(database file: URL, live: Bool = false, now: Date) throws {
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
#endif
