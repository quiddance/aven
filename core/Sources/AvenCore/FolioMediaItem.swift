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

    // Canvas normalizes pasted URLs and checks canonical sources against their
    // stored kind. The caller supplies the pinned renderer's C entry point.
    package struct Provider: Decodable, Sendable {
        package typealias Resolver = (
            UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int
        ) -> Int
        package let kind: Kind
        package let source: String
        package let url: URL
        package let name: String
        package let label: String
        package let width: Int
        package let height: Int
        package let bar: Int

        package var title: String { String(label.capitalized.prefix(120)) }

        fileprivate static func resolve(
            _ source: String, matching kind: Kind? = nil, using resolver: Resolver
        ) -> Self? {
            guard !source.isEmpty, source.utf8.count <= 4096 else { return nil }
            let expected = Array((kind?.rawValue ?? "").utf8)
            var data = Data(count: 16 * 1024)
            let count = data.withUnsafeMutableBytes { output in
                Data(source.utf8).withUnsafeBytes { input in
                    expected.withUnsafeBufferPointer { token in
                        resolver(
                            input.bindMemory(to: UInt8.self).baseAddress, input.count,
                            token.baseAddress, token.count, output.bindMemory(to: UInt8.self).baseAddress,
                            output.count)
                    }
                }
            }
            guard count > 0, count <= data.count,
                let result = try? JSONDecoder().decode(Self.self, from: data.prefix(count)),
                !result.kind.local
            else { return nil }
            if let kind, result.kind != kind || !source.utf8.elementsEqual(result.source.utf8) { return nil }
            return result
        }
    }

    package static func link(_ input: String, using resolver: Provider.Resolver) -> Self? {
        guard let provider = Provider.resolve(input.trimmingCharacters(in: .whitespacesAndNewlines), using: resolver)
        else { return nil }
        return Self(
            kind: provider.kind, source: provider.source, name: provider.title, width: provider.width,
            height: provider.height)
    }

    package func provider(using resolver: Provider.Resolver) -> Provider? {
        kind.local ? nil : Provider.resolve(source, matching: kind, using: resolver)
    }

    // A native card without an inline player still opens the canonical page.
    // The embed URL belongs solely to a client that supports playback.
    package func linkCard(in directory: URL, using resolver: Provider.Resolver) -> FolioLinkCache? {
        if kind == .page { return page(in: directory) }
        guard let provider = provider(using: resolver), let url = URL(string: provider.source),
            FolioLinkCache.allowed(url)
        else { return nil }
        return FolioLinkCache(url: url, preview: nil, response: nil, mime: nil)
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

    package func page(in directory: URL) -> FolioLinkCache? {
        guard kind == .page, let file = file(in: directory) else { return nil }
        return FolioLinkCache.read(file)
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
    package func insertLocalImage(
        _ id: UUID, bytes: Data, ext: String, width: Int, height: Int, accept: (Data) -> Bool
    ) throws -> Bool {
        try insertMedia(id, accept: accept) { directory in
            try FolioMediaItem.storeImage(bytes, ext: ext, width: width, height: height, in: directory)
        }
    }

    package func insertLocalLink(
        _ id: UUID, link: FolioLinkCache, title: String, accept: (Data) -> Bool
    ) throws -> Bool {
        try insertMedia(id, accept: accept) { try link.store(title: title, in: $0) }
    }

    /// Discard newly staged media only when Canvas rejects it. A failed
    /// subsequent save, undo or delete can still require the original bytes.
    private func insertMedia(
        _ id: UUID, accept: (Data) -> Bool, store: (URL) throws -> FolioMediaItem
    ) throws -> Bool {
        guard let item = entry(id), try !needsSharingClient(item) else { return false }
        let directory = mediaDirectory(id)
        let media = try store(directory)
        guard let record = try? JSONEncoder().encode(media), accept(record) else {
            if let file = media.file(in: directory) { try FolioFiles.removeSingleItem(file) }
            return false
        }
        return true
    }
}

extension FolioMediaItem {
    /// Publication keeps the local source token. Inspect bytes so a hydrated
    /// PNG under an original TIFF filename is never transcoded a second time.
    package func sharedBytes(_ data: Data, renderPNG: (Data) throws -> Data) throws -> Data {
        if kind == .page { return try FolioLinkCache.pagePreview(data) }
        guard kind == .image else { return data }
        let tiff = data.starts(with: [0x49, 0x49, 0x2a, 0]) || data.starts(with: [0x4d, 0x4d, 0, 0x2a])
        let heic =
            data.count >= 12 && data.dropFirst(4).starts(with: "ftyp".utf8)
            && ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(
                String(decoding: data.dropFirst(8).prefix(4), as: UTF8.self))
        if tiff || heic { return try renderPNG(data) }
        return data
    }
}
