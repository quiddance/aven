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

    package static func pagePreview(_ bytes: Data) throws -> Data {
        let page = try PropertyListDecoder().decode(Self.self, from: bytes)
        guard allowed(page.url) else { throw FolioPublicationError.invalid }
        let preview = Self(url: page.url, preview: page.preview, response: nil, mime: nil, summary: page.summary)
        return try PropertyListEncoder().encode(preview)
    }
}
