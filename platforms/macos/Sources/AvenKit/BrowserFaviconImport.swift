import AvenCore
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct BrowserFaviconImport: Sendable {
    enum Format: Sendable { case chromium, gecko }
    let file: URL
    let format: Format

    static func discover(in directory: URL, format: Format) -> Self? {
        LocalBrowserImport.file(
            in: directory, named: format == .chromium ? "Favicons" : "favicons.sqlite", limit: 512 * 1024 * 1024
        ).map { Self(file: $0, format: format) }
    }

    func read(urls: Set<URL>, byteLimit: Int) throws -> [URL: Data] {
        guard !urls.isEmpty, urls.count <= 20_000, byteLimit > 0,
            file.resolvingSymlinksInPath().path == file.standardizedFileURL.path
        else { return [:] }
        do {
            return try read(database: ImportDatabase(file, live: true), urls: urls, byteLimit: byteLimit)
        } catch {
            // Chromium holds exclusive cache locks even while idle. Never clone pending transactions.
            func cleanSidecars() -> Bool {
                ["-journal", "-wal", "-shm"].allSatisfy { suffix in
                    let path = URL(fileURLWithPath: file.path + suffix)
                    var status = stat()
                    guard lstat(path.path, &status) == 0 else { return errno == ENOENT }
                    guard (status.st_mode & S_IFMT) == S_IFREG else { return false }
                    guard path.resolvingSymlinksInPath().path == path.standardizedFileURL.path,
                        let info = try? path.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                        info.isRegularFile == true
                    else { return false }
                    return suffix == "-shm" || info.fileSize == 0
                }
            }
            guard cleanSidecars() else { throw ProfileDataImportError.invalidFile }
            let bytes = try LocalBrowserImport.read(file, limit: 64 * 1024 * 1024)
            guard cleanSidecars(), bytes == (try LocalBrowserImport.read(file, limit: 64 * 1024 * 1024)),
                cleanSidecars()
            else { throw ProfileDataImportError.invalidFile }
            guard let temporary = realpath(FileManager.default.temporaryDirectory.path, nil) else {
                throw ProfileDataImportError.invalidFile
            }
            defer { free(temporary) }
            let directory = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            let copy = directory.appendingPathComponent("favicons.sqlite")
            try bytes.write(to: copy, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            let database = try ImportDatabase(copy)
            var valid = false
            try database.read("PRAGMA quick_check(1)") { valid = $0.text(0) == "ok" }
            guard valid else { throw ProfileDataImportError.invalidFile }
            return try read(database: database, urls: urls, byteLimit: byteLimit)
        }
    }

    private func read(database: ImportDatabase, urls: Set<URL>, byteLimit: Int) throws -> [URL: Data] {
        var pageIDs = [URL: Int64]()
        if format == .gecko {
            // Gecko indexes hashes, not page_url. Scan names once, then use indexed page IDs.
            try database.read("SELECT id, page_url FROM moz_pages_w_icons LIMIT 1000000") { row in
                guard let value = row.text(1), let url = URL(string: value), urls.contains(url), pageIDs[url] == nil,
                    row.integer(0) > 0
                else { return }
                pageIDs[url] = row.integer(0)
            }
        }
        let query: String
        switch format {
        case .chromium:
            query = """
                SELECT b.image_data FROM icon_mapping m
                JOIN favicon_bitmaps b ON b.icon_id = m.icon_id
                WHERE m.page_url = ? AND b.width BETWEEN 1 AND 1024 AND b.height BETWEEN 1 AND 1024
                ORDER BY ABS(b.width - 32), b.last_updated DESC, b.id DESC LIMIT 8
                """
        case .gecko:
            query = """
                SELECT i.data FROM moz_icons_to_pages m JOIN moz_icons i ON i.id = m.icon_id
                WHERE m.page_id = ? AND i.width BETWEEN 1 AND 1024
                ORDER BY ABS(i.width - 32), i.expire_ms DESC, i.id DESC LIMIT 8
                """
        }
        var result = [URL: Data](), bytes = 0
        var normalized = [Data: Data]()
        for url in urls.sorted(by: { $0.absoluteString < $1.absoluteString }) {
            guard ArcSidebarImport.webURL(url.absoluteString) != nil else { continue }
            if format == .gecko, pageIDs[url] == nil { continue }
            let key = format == .gecko ? String(pageIDs[url] ?? 0) : url.absoluteString
            var image: Data?
            try database.read(query, parameters: [key]) { row in
                guard image == nil, let raw = row.blob(0), !raw.isEmpty else { return }
                if let cached = normalized[raw] { image = cached; return }
                guard let png = Self.png(raw), bytes + png.count <= byteLimit else { return }
                normalized[raw] = png
                image = png
            }
            if let image, bytes + image.count <= byteLimit {
                result[url] = image; bytes += image.count
            }
            if bytes >= byteLimit { break }
        }
        return result
    }

    private static func png(_ data: Data) -> Data? {
        guard data.count <= 32_768,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?,
            [UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier, UTType.ico.identifier].contains(
                type),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...1024).contains(width), (1...1024).contains(height),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 32,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), output.length <= 32_768 else { return nil }
        return output as Data
    }
}
