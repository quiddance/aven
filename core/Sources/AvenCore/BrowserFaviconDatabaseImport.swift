import Foundation

/// One selected source profile. The host owns the database and decodes only
/// the bounded raster candidates requested by this plan.
package struct BrowserFaviconDatabaseImport {
    package enum Format: Sendable { case chromium, gecko }
    package static let maximumURLs = 20_000
    package static let maximumBlob = 32_768
    package static let maximumBytes = 8 * 1024 * 1024
    package static let geckoPages = "SELECT id, page_url FROM moz_pages_w_icons LIMIT 1000000"

    private let format: Format
    private let urls: Set<URL>
    private var pageIDs = [URL: Int64]()

    package init?(format: Format, urls: Set<URL>) {
        guard !urls.isEmpty, urls.count <= Self.maximumURLs else { return nil }
        self.format = format
        self.urls = urls.filter { ArcSidebarImport.webURL($0.absoluteString) != nil }
        guard !self.urls.isEmpty else { return nil }
    }

    // Gecko indexes page hashes. Scan names once and retain only exact
    // matches, then fetch image candidates by indexed page ID.
    package mutating func addPage(id: Int64, address: String) {
        guard format == .gecko, id > 0, address.utf8.count <= 8192,
            let url = URL(string: address), url.absoluteString == address, urls.contains(url), pageIDs[url] == nil
        else { return }
        pageIDs[url] = id
    }

    private var query: String {
        switch format {
        case .chromium:
            """
            SELECT b.image_data FROM icon_mapping m
            JOIN favicon_bitmaps b ON b.icon_id = m.icon_id
            WHERE m.page_url COLLATE BINARY = ? AND b.width BETWEEN 1 AND 1024 AND b.height BETWEEN 1 AND 1024
            ORDER BY ABS(b.width - 32), b.last_updated DESC, b.id DESC LIMIT 8
            """
        case .gecko:
            """
            SELECT i.data FROM moz_icons_to_pages m JOIN moz_icons i ON i.id = m.icon_id
            WHERE m.page_id = ? AND i.width BETWEEN 1 AND 1024
            ORDER BY ABS(i.width - 32), i.expire_ms DESC, i.id DESC LIMIT 8
            """
        }
    }

    package func read(
        byteLimit: Int, candidates: (String, String) throws -> [Data], png: (Data) -> Data?
    ) rethrows -> [URL: Data] {
        var remaining = min(byteLimit, Self.maximumBytes)
        var result = [URL: Data]()
        var normalized = [Data: Data]()
        var cacheBytes = 0
        for url in urls.sorted(by: { $0.absoluteString < $1.absoluteString }) {
            guard remaining > 0 else { break }
            let key: String
            if format == .gecko {
                guard let id = pageIDs[url] else { continue }
                key = String(id)
            } else {
                key = url.absoluteString
            }
            for raw in try candidates(query, key).prefix(8) {
                guard !raw.isEmpty, raw.count <= Self.maximumBlob,
                    let image = normalized[raw] ?? png(raw), !image.isEmpty,
                    image.count <= Self.maximumBlob, image.count <= remaining
                else { continue }
                if normalized[raw] == nil, cacheBytes + raw.count <= Self.maximumBytes {
                    normalized[raw] = image
                    cacheBytes += raw.count
                }
                result[url] = image
                remaining -= image.count
                break
            }
        }
        return result
    }
}
