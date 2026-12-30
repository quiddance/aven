import Foundation

/// The original HTTP response and MIME type stay in the local cache.
package struct FolioLinkCache: Codable, Sendable {
    package let url: URL
    package let preview: Data?
    package let response: Data?
    package let mime: String?
    package var summary: String?

    package init(url: URL, preview: Data?, response: Data?, mime: String?, summary: String? = nil) {
        self.url = url
        self.preview = preview
        self.response = response
        self.mime = mime
        self.summary = summary
    }

    package static func allowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
            url.host?.isEmpty == false, url.user == nil, url.password == nil,
            url.absoluteString.utf8.count <= 4096
        else { return false }
        return true
    }

    // All clients use the original destination, never its copy-cleaned form.
    package static func droppedURL(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 4096, !value.contains(where: \.isWhitespace) else { return nil }
        let lower = value.lowercased()
        let address =
            lower.hasPrefix("www.") || lower.hasPrefix("youtu.be/") || lower.hasPrefix("youtube.com/")
                || lower.hasPrefix("open.spotify.com/") || lower.hasPrefix("music.apple.com/")
                || lower.hasPrefix("music.youtube.com/")
            ? "https://" + value : value
        guard let url = URL(string: address), FolioLinkCache.allowed(url)
        else { return nil }
        return url
    }

    package static let byteLimit = 12 * 1024 * 1024

    package static func read(_ file: URL) -> Self? {
        guard file.isFileURL, file.pathExtension == "foliolink",
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let size = attributes[.size] as? NSNumber, (1...byteLimit).contains(size.intValue),
            let handle = try? FileHandle(forReadingFrom: file)
        else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: size.intValue + 1), data.count == size.intValue,
            let entry = try? PropertyListDecoder().decode(Self.self, from: data), allowed(entry.url)
        else { return nil }
        return entry
    }

    package func store(title: String, in directory: URL) throws -> FolioMediaItem {
        guard Self.allowed(url) else { throw URLError(.unsupportedURL) }
        let data = try PropertyListEncoder().encode(self)
        guard data.count <= Self.byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        let source = try FolioMediaItem.write(data, ext: "foliolink", in: directory)
        let name = title.isEmpty || title.utf8.count > 1024 ? url.host ?? "Link" : title
        return FolioMediaItem(
            kind: .page, source: source, name: name, width: 368,
            height: (preview == nil ? 76 : 282) + (summary == nil ? 0 : 38))
    }

    package static func pagePreview(_ bytes: Data) throws -> Data {
        let page = try PropertyListDecoder().decode(Self.self, from: bytes)
        guard allowed(page.url) else { throw FolioPublicationError.invalid }
        let preview = Self(url: page.url, preview: page.preview, response: nil, mime: nil, summary: page.summary)
        return try PropertyListEncoder().encode(preview)
    }
}
