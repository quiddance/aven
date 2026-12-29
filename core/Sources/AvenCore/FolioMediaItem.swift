import Foundation

/// The Canvas media record. Local sources are opaque names scoped to one Folio.
package struct FolioMediaItem: Codable, Equatable, Sendable {
    package enum Kind: String, Codable, Sendable {
        case image, video, audio, youtube, music, apple, spotify, page
        package var local: Bool { self == .image || self == .video || self == .audio || self == .page }
    }

    package let kind: Kind
    package let source: String
    package var name: String
    package var width: Int
    package var height: Int
    package var crop: [Double] = [0, 0, 1, 1]
    package var turns = 0
    package var flipped = false

    package init(kind: Kind, source: String, name: String, width: Int, height: Int) {
        self.kind = kind
        self.source = source
        self.name = name
        self.width = width
        self.height = height
    }

    package static func fit(width: Int, height: Int) -> (Int, Int) {
        let scale = min(1, 480 / Double(max(1, width)), 340 / Double(max(1, height)))
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    private static func folder(_ url: URL) -> Bool {
        guard url.isFileURL,
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
        else { return false }
        #if os(Windows)
            return true
        #else
            return url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path
        #endif
    }

    package func file(in directory: URL?) -> URL? {
        guard let directory, kind.local, FolioFiles.assetName(source), Self.folder(directory) else { return nil }
        let file = directory.appendingPathComponent(source)
        guard
            (try? FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType) == .typeRegular
        else { return nil }
        return file
    }

    package func imageData(in directory: URL, limit: Int) -> Data? {
        guard kind == .image, limit > 0, limit < Int.max, let url = file(in: directory),
            let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: limit + 1), !bytes.isEmpty, bytes.count <= limit else {
            return nil
        }
        return bytes
    }

    package static func store(ext: String, in directory: URL, write: (URL) throws -> Void) throws -> String {
        let source = UUID().uuidString + "." + ext
        guard FolioFiles.assetName(source) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard folder(directory) else { throw CocoaError(.fileWriteNoPermission) }
        try write(directory.appendingPathComponent(source))
        return source
    }

    package static func write(_ data: Data, ext: String, in directory: URL) throws -> String {
        try store(ext: ext, in: directory) { try data.write(to: $0, options: .atomic) }
    }

    package static func storeImage(
        _ data: Data, ext: String, width: Int, height: Int, name: String = "Image", in directory: URL
    ) throws -> Self {
        guard width > 0, height > 0, !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let size = fit(width: width, height: height)
        let source = try write(data, ext: ext, in: directory)
        return Self(
            kind: .image, source: source, name: name.isEmpty || name.utf8.count > 1024 ? "Image" : name,
            width: size.0, height: size.1)
    }
}

extension LocalFolioLibrary {
    /// Discard a newly staged image only when Canvas rejects it. A failed
    /// subsequent save, undo or delete can still require the original bytes.
    package func insertLocalImage(
        _ id: UUID, bytes: Data, ext: String, width: Int, height: Int, accept: (Data) -> Bool
    ) throws -> Bool {
        guard let item = entry(id), try !needsSharingClient(item) else { return false }
        let directory = mediaDirectory(id)
        let image = try FolioMediaItem.storeImage(bytes, ext: ext, width: width, height: height, in: directory)
        guard let record = try? JSONEncoder().encode(image), accept(record) else {
            if let file = image.file(in: directory) { try FolioFiles.removeSingleItem(file) }
            return false
        }
        return true
    }
}
