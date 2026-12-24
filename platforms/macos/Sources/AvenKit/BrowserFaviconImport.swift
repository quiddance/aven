import AvenCore
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct BrowserFaviconImport: Sendable {
    typealias Format = BrowserFaviconDatabaseImport.Format
    let file: URL
    let format: Format

    static func discover(in directory: URL, format: Format) -> Self? {
        LocalBrowserImport.file(
            in: directory, named: format == .chromium ? "Favicons" : "favicons.sqlite", limit: 512 * 1024 * 1024
        ).map { Self(file: $0, format: format) }
    }

    func read(urls: Set<URL>, byteLimit: Int) throws -> [URL: Data] {
        guard !urls.isEmpty, urls.count <= BrowserFaviconDatabaseImport.maximumURLs, byteLimit > 0,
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
        guard var plan = BrowserFaviconDatabaseImport(format: format, urls: urls) else { return [:] }
        if format == .gecko {
            try database.read(BrowserFaviconDatabaseImport.geckoPages) { row in
                if let address = row.text(1) { plan.addPage(id: row.integer(0), address: address) }
            }
        }
        return try plan.read(
            byteLimit: byteLimit,
            candidates: { query, key in
                var rows = [Data]()
                try database.read(query, parameters: [key]) { row in
                    if let bytes = row.blob(0) { rows.append(bytes) }
                }
                return rows
            }, png: Self.png)
    }

    private static func png(_ data: Data) -> Data? {
        guard data.count <= BrowserFaviconDatabaseImport.maximumBlob,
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
        guard CGImageDestinationFinalize(destination), output.length <= BrowserFaviconDatabaseImport.maximumBlob
        else { return nil }
        return output as Data
    }
}
