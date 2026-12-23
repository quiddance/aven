#if AVEN_FOLIO
    import AppKit
    import ImageIO
    import SwiftUI
    import UniformTypeIdentifiers

    // Inert bytes only. Rendering a saved card never executes a document or reloads a URL.
    struct FolioLinkCache: Codable, Sendable {
        let url: URL
        let preview: Data?
        let response: Data?
        let mime: String?
        var summary: String? = nil

        static func allowed(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
                url.host?.isEmpty == false, url.user == nil, url.password == nil,
                url.absoluteString.utf8.count <= 4096
            else { return false }
            return true
        }

        static func read(_ file: URL) -> Self? {
            guard file.pathExtension == "foliolink",
                let count = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, count <= 12 * 1024 * 1024,
                let data = try? Data(contentsOf: file),
                let entry = try? PropertyListDecoder().decode(Self.self, from: data), allowed(entry.url)
            else { return nil }
            return entry
        }

        static func write(_ data: Data, ext: String, in directory: URL) throws -> String {
            let fm = FileManager.default
            try fm.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard directory.resolvingSymlinksInPath().path == directory.path else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let file = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try data.write(to: file, options: .atomic)
            return file.lastPathComponent
        }

        static let imageLimit = 64 * 1024 * 1024

        static func image(_ data: Data, name: String, in directory: URL) throws -> FolioMedia {
            guard data.count <= imageLimit,
                let decoder = CGImageSourceCreateWithData(data as CFData, nil),
                let type = CGImageSourceGetType(decoder), let image = UTType(type as String),
                image.conforms(to: .image), let ext = image.preferredFilenameExtension,
                ext.utf8.count <= 12, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
                let frame = CGImageSourceCreateThumbnailAtIndex(
                    decoder, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1024,
                    ] as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            let size = FolioMedia.fit(width: frame.width, height: frame.height)
            let source = try write(data, ext: ext, in: directory)
            return FolioMedia(
                kind: .image, source: source, name: name.isEmpty || name.utf8.count > 1024 ? "Image" : name,
                width: size.0, height: size.1)
        }

        func store(title: String, in directory: URL) throws -> FolioMedia {
            guard Self.allowed(url) else { throw URLError(.unsupportedURL) }
            let data = try PropertyListEncoder().encode(self)
            guard data.count <= 12 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
            let source = try Self.write(data, ext: "foliolink", in: directory)
            let name = title.isEmpty || title.utf8.count > 1024 ? url.host ?? "Link" : title
            return FolioMedia(
                kind: .page, source: source, name: name, width: 368,
                height: (preview == nil ? 76 : 282) + (summary == nil ? 0 : 38))
        }

        @MainActor static func snapshot(_ image: NSImage) -> Data? {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            let scale = min(1.0, 1440 / CGFloat(cg.width), 1440 / CGFloat(cg.height))
            let w = max(1, Int(CGFloat(cg.width) * scale)), h = max(1, Int(CGFloat(cg.height) * scale))
            guard
                let context = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let frame = context.makeImage() else { return nil }
            return NSBitmapImageRep(cgImage: frame).representation(using: .jpeg, properties: [.compressionFactor: 0.88])
        }

        @MainActor func poster(_ item: FolioMedia) -> FolioPixels? {
            let image = preview.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
            // Lay out at the card's aspect ratio so a side resize changes the
            // crop instead of stretching the screenshot and its caption.
            let ratio = CGFloat(item.width) / CGFloat(item.height)
            let caption: CGFloat = summary == nil ? 76 : 114
            let width = max(368, (caption + (image == nil ? 0 : 206)) * ratio)
            let height = width / ratio
            let card = VStack(spacing: 0) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .frame(width: width, height: height - caption).clipped()
                }
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if let summary {
                            Text(verbatim: summary).font(.system(size: 13)).lineLimit(2).foregroundStyle(.secondary)
                        }
                        Text(verbatim: url.absoluteString).font(.system(size: 12)).lineLimit(1)
                            .truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(avenSymbol: "arrow.up.right").font(.system(size: 14, weight: .medium))
                }.padding(.horizontal, 17).frame(width: width, height: image == nil ? height : caption)
            }
            .foregroundStyle(Color(white: 0.14)).background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.black.opacity(0.14)))
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: card)
            renderer.scale = min(2, 2048 / max(width, height))
            return renderer.cgImage.flatMap(FolioPixels.init)
        }
    }
#endif
