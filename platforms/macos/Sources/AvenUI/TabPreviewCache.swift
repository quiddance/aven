import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A preview belongs to one navigation in one workspace. Never put an address
/// or a page title in a file name or write a full-size screenshot.
struct TabPreviewKey: Hashable, Sendable {
    let id: UUID
    let space: UUID
    let profile: UUID
    let url: URL
    let persistent: Bool

    var filename: String {
        let identity = [id.uuidString, space.uuidString, profile.uuidString, url.absoluteString].joined(separator: "\n")
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }
}

/// All windows of a workspace share one serial file queue. A read after a
/// capture sees its completed write, and a later cleanup cannot race it.
struct TabPreviewCache: Sendable {
    private static let queue = DispatchQueue(label: "dev.aven.tab-previews", qos: .utility)
    private static let limit = 128
    let directory: URL

    init(workspace: URL) {
        directory = workspace.deletingLastPathComponent()
            .appendingPathComponent(workspace.lastPathComponent + ".tab-previews", isDirectory: true)
    }

    private func ready(create: Bool = false) -> Bool {
        let files = FileManager.default
        do {
            var url = directory
            if create && !files.fileExists(atPath: url.path) {
                try files.createDirectory(
                    at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try url.setResourceValues(values)
            }
            let attributes = try files.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType == .typeDirectory
                && attributes[.posixPermissions] as? Int == 0o700
        } catch {
            return false
        }
    }

    func save(_ image: CGImage, for key: TabPreviewKey) {
        guard key.persistent else { return }
        Self.queue.async {
            guard ready(create: true) else { return }
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data, UTType.jpeg.identifier as CFString, 1, nil)
            else { return }
            let options = [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
            CGImageDestinationAddImage(destination, image, options)
            guard CGImageDestinationFinalize(destination), data.length <= 256 * 1024 else { return }
            let path = directory.appendingPathComponent(key.filename)
            do {
                try (data as Data).write(to: path, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
                _ = prune(keeping: nil)
            } catch {
                // A cache miss must never interrupt browsing.
            }
        }
    }

    private func prune(keeping valid: Set<String>?) -> [String] {
        let files = FileManager.default
        let entries =
            (try? files.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
            )) ?? []
        let ordered = entries.compactMap { url -> (URL, Date)? in
            guard url.pathExtension == "jpg", url.lastPathComponent.count == 68,
                url.deletingPathExtension().lastPathComponent.allSatisfy(\.isHexDigit),
                let info = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
                ]
                ),
                info.isRegularFile == true, info.isSymbolicLink != true
            else { return nil }
            return (url, info.contentModificationDate ?? .distantPast)
        }.sorted { $0.1 > $1.1 }
        var kept = [String]()
        for (url, _) in ordered {
            if kept.count < Self.limit && valid?.contains(url.lastPathComponent) != false {
                kept.append(url.lastPathComponent)
            } else {
                try? files.removeItem(at: url)
            }
        }
        return kept
    }

    /// Pass the whole workspace when pruning, never a single window's projection.
    func restore(_ keys: [TabPreviewKey], pruneMissing: Bool, prewarm: Bool = true) async -> [TabPreviewKey: CGImage] {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                var images = [TabPreviewKey: CGImage]()
                defer { continuation.resume(returning: images) }
                guard ready() else { return }
                var allowed = [String: TabPreviewKey]()
                for key in keys where key.persistent { allowed[key.filename] = key }
                let names = pruneMissing ? prune(keeping: Set(allowed.keys)) : Array(allowed.keys)
                guard prewarm else { return }
                for name in names.prefix(24) {
                    let url = directory.appendingPathComponent(name)
                    guard let key = allowed[name],
                        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                        attributes[.type] as? FileAttributeType == .typeRegular,
                        let size = attributes[.size] as? Int, size > 0, size <= 256 * 1024,
                        let data = try? Data(contentsOf: url),
                        data.starts(with: [0xff, 0xd8, 0xff]), data.suffix(2) == Data([0xff, 0xd9]),
                        let source = CGImageSourceCreateWithData(data as CFData, nil),
                        CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                        let image = CGImageSourceCreateThumbnailAtIndex(
                            source, 0,
                            [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: 480,
                                kCGImageSourceShouldCacheImmediately: true,
                            ] as CFDictionary)
                    else { continue }
                    images[key] = image
                }
            }
        }
    }
}
