#if AVEN_FOLIO_FILES
    import AvenKit
    import CAvenFolio
    import Foundation
    import UniformTypeIdentifiers

    enum FolioFileFormat: UInt32, CaseIterable {
        case folio, png, pdf

        var type: UTType {
            switch self {
            case .folio: UTType(exportedAs: "dev.aven.folio", conformingTo: .data)
            case .png: .png
            case .pdf: .pdf
            }
        }

        var label: String {
            switch self {
            case .folio: "Folio (.folio)"
            case .png: "PNG Image"
            case .pdf: "PDF Document"
            }
        }

        var suffix: String { String(describing: self) }
    }

    private extension Data {
        func withFileBytes<T>(_ body: (AvenFileBytes) -> T) -> T {
            withUnsafeBytes { body(AvenFileBytes(ptr: $0.bindMemory(to: UInt8.self).baseAddress, count: $0.count)) }
        }
    }

    private extension AvenFileBytes {
        var copy: Data {
            guard let ptr, count > 0 else { return Data() }
            return Data(bytes: ptr, count: count)
        }

        var text: String { String(decoding: copy, as: UTF8.self) }
    }

    struct FolioArchive: Sendable {
        let title: String
        let drawing: Data
        let media: [String: Data]
        let missing: Int

        struct Problem: LocalizedError {
            let message: String
            init(_ message: String) { self.message = message }
            var errorDescription: String? { message }
        }

        private static func check(_ status: UInt32) throws {
            switch status {
            case 0: return
            case 2: throw Problem("The Folio or one of its attachments is too large.")
            case 3: throw Problem("This Folio uses a different file version. Try updating Aven.")
            case 4: throw Problem("Add something to the canvas before exporting an image or PDF.")
            case 5: throw Problem("The graphics device couldn’t render this Folio.")
            default: throw Problem("This file is incomplete or isn’t a portable Folio.")
            }
        }

        private static func read(_ url: URL, limit: Int) throws -> Data {
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            let fd = url.withUnsafeFileSystemRepresentation { path in
                path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
            }
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var metadata = stat()
            guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            try check(metadata.st_size > limit ? 2 : 0)
            var bytes = Data()
            while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                try Task.checkCancellation()
                if bytes.count + chunk.count > limit { try check(2) }
                bytes.append(chunk)
            }
            return bytes
        }

        static func checkDestination(_ url: URL, outside library: URL) throws {
            guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
            var relationship = FileManager.URLRelationship.other
            try FileManager.default.getRelationship(
                &relationship, ofDirectoryAt: library.resolvingSymlinksInPath(),
                toItemAt: url.deletingLastPathComponent().resolvingSymlinksInPath())
            guard relationship == .other else {
                throw Problem("Choose a destination outside Aven’s Folio Library.")
            }
        }

        static func save(_ data: Data, to url: URL, outside library: URL) async throws {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try checkDestination(url, outside: library)
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
        }

        static func load(_ url: URL) async throws -> Self {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try read(url, limit: 256 * 1024 * 1024)
            let handle = aven_file_new()
            defer { aven_file_free(handle) }
            try check(data.withFileBytes { aven_file_unpack(handle, $0) })
            var document = AvenFilePart()
            guard aven_file_read(handle, 0, &document) else { throw CocoaError(.fileReadCorruptFile) }
            var assets = [String: Data]()
            var item = AvenFilePart()
            while aven_file_read(handle, assets.count + 1, &item) {
                try Task.checkCancellation()
                let source = item.name.text
                if item.url.count == 0 {
                    assets[source] = item.data.copy
                } else {
                    guard let link = URL(string: item.url.text), FolioLinkCache.allowed(link) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let cache = FolioLinkCache(
                        url: link, preview: item.data.count == 0 ? nil : item.data.copy,
                        response: nil, mime: nil, summary: item.summary.count == 0 ? nil : item.summary.text)
                    let bytes = try PropertyListEncoder().encode(cache)
                    try check(bytes.count > 12 * 1024 * 1024 ? 2 : 0)
                    assets[source] = bytes
                }
            }
            return Self(
                title: document.name.text, drawing: document.data.copy, media: assets,
                missing: aven_file_missing(handle))
        }

        private struct Page: Decodable {
            let media: [String: FolioMedia]?
        }

        private static func addOriginal(_ item: FolioMedia, file: URL, to handle: OpaquePointer?) throws {
            let bytes = try read(file, limit: item.kind == .page ? 12 * 1024 * 1024 : 128 * 1024 * 1024)
            let cache = item.kind == .page ? try PropertyListDecoder().decode(FolioLinkCache.self, from: bytes) : nil
            let payload = item.kind == .page ? cache?.preview ?? Data() : bytes
            let status = Data(item.source.utf8).withFileBytes { name in
                Data((cache?.url.absoluteString ?? "").utf8).withFileBytes { url in
                    Data((cache?.summary ?? "").utf8).withFileBytes { summary in
                        payload.withFileBytes { data in
                            aven_file_add(handle, .init(name: name, url: url, summary: summary, data: data), 0, 0, 0)
                        }
                    }
                }
            }
            try check(status)
        }

        static func export(title: String, drawing: Data, directory: URL, format: FolioFileFormat) async throws -> (
            Data, Int
        ) {
            let handle = aven_file_new()
            defer { aven_file_free(handle) }
            var seen = Set<String>()
            for (key, item) in try JSONDecoder().decode(Page.self, from: drawing).media ?? [:] {
                try Task.checkCancellation()
                guard item.kind.local, let id = UInt32(key) else { continue }
                if format != .folio && item.kind != .image && item.kind != .page { continue }
                guard let file = item.file(in: directory) else {
                    // A missing original can be omitted. Permissions and unsafe
                    // paths are failures, not permission to silently drop data.
                    do {
                        _ = try FileManager.default.attributesOfItem(
                            atPath: directory.appendingPathComponent(item.source).path)
                    } catch CocoaError.fileReadNoSuchFile { continue }
                    throw CocoaError(.fileReadNoPermission)
                }
                if format == .folio {
                    if seen.insert(item.source).inserted { try addOriginal(item, file: file, to: handle) }
                } else if let image = await FolioPixels.decode(item, file: file) {
                    try check(
                        image.bytes.withFileBytes {
                            aven_file_add(
                                handle, .init(name: .init(), url: .init(), summary: .init(), data: $0),
                                id, UInt32(image.width), UInt32(image.height))
                        })
                }
            }
            try Task.checkCancellation()
            let status = Data(title.utf8).withFileBytes { name in
                drawing.withFileBytes { aven_file_export(handle, format.rawValue, name, $0) }
            }
            try check(status)
            var output = AvenFilePart()
            guard aven_file_read(handle, 0, &output) else { throw CocoaError(.fileWriteUnknown) }
            return (output.data.copy, aven_file_missing(handle))
        }
    }
#endif
