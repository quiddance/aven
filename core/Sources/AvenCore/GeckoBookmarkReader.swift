import Foundation

/// Zen and Firefox bookmark rows belong to the whole source profile.
/// Preserve sibling order. A broken bookmark must never become a folder.
package struct GeckoBookmarkReader {
    private static let maximumRows = 20_000
    package static let query = """
        SELECT b.id, b.parent, b.guid, b.title,
               CASE WHEN b.type = 1 THEN COALESCE(p.url, '') END
        FROM moz_bookmarks b
        LEFT JOIN moz_places p ON b.type = 1 AND p.id = b.fk
        WHERE b.type IN (1, 2)
        ORDER BY b.parent, b.position, b.id LIMIT \(maximumRows + 1)
        """

    private var records = [BookmarkImport.GeckoBookmark]()
    private var ids = Set<Int64>()
    private var remainingBytes = 64 * 1024 * 1024

    package init() {}

    package mutating func append(id: Int64, parent: Int64, guid: String?, title: String, url: String?) throws {
        guard records.count < Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
        guard id > 0, parent >= 0, id != parent, ids.insert(id).inserted else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        for field in [guid, title, url].compactMap({ $0 }) {
            guard field.utf8.count <= 32_768, field.utf8.count <= remainingBytes else {
                throw WorkspaceMigrationError.oversizedFile
            }
            guard !field.utf8.contains(0) else { throw WorkspaceMigrationError.invalidBookmarks }
            remainingBytes -= field.utf8.count
        }
        records.append(.init(id: id, parent: parent, title: title, url: url, guid: guid))
    }

    package func bookmarks() throws -> BookmarkImport {
        try BookmarkImport.gecko(records)
    }
}
