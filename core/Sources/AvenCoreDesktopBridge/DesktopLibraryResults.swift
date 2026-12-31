import Foundation

/// One owner-thread transfer for one archive scope and exact search lifetime.
final class DesktopLibraryResults {
    typealias Archive = DesktopLibraryArchive

    private struct Frame: Encodable {
        struct Row: Encodable {
            let id: UUID
            let title: String
            let host: String
            let closedAt: Double
            let enabled: Bool

            init(_ row: Archive.Row) {
                id = row.id
                host = row.host
                closedAt = row.closedAt.timeIntervalSince1970
                enabled = row.enabled
                // A tab title can itself be the address. Keep address fallbacks out of the wire.
                let lower = row.title.lowercased()
                let address =
                    lower.contains("://") || lower.contains("about:blank")
                    || (!host.isEmpty && lower.contains(host.lowercased() + "/"))
                title = address ? "" : row.title
            }
        }

        let version = 1
        let session: UUID
        let revision: UInt64
        let restoring: Bool
        let rows: [Row]
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private weak var owner: DesktopWorkspace?
    private let scope: Archive.Scope
    private var query: String
    private var displayed: Archive?

    init(owner: DesktopWorkspace, scope: Archive.Scope, query: String) {
        self.owner = owner
        self.scope = scope
        self.query = query
    }

    private func matches(_ current: Archive.Scope, _ search: String) -> Bool {
        current == scope && query.utf8.elementsEqual(search.utf8)
    }

    /// Empty v1 status after the search owner checks access. Never read or arm archive targets.
    func emptyStatus(in current: Archive.Scope, query: String) -> Data? {
        retire()
        guard owner != nil, matches(current, query), revision < UInt64.max else { return nil }
        revision += 1
        return try? JSONEncoder().encode(Frame(session: session, revision: revision, restoring: false, rows: []))
    }

    /// Send the revision independently, even on a failed read. A valid empty frame is distinct from denial.
    func refresh(in current: Archive.Scope, query: String, restoring: Bool) -> Data? {
        retire()
        guard revision < UInt64.max else { return nil }
        revision += 1
        guard matches(current, query), let archive = owner?.libraryArchive(in: current, query: query) else {
            return nil
        }
        let rows = archive.rows.map(Frame.Row.init)
        guard rows.allSatisfy({ !$0.title.contains("\0") && !$0.host.contains("\0") }) else { return nil }
        let frame = Frame(session: session, revision: revision, restoring: restoring, rows: rows)
        guard let bytes = try? JSONEncoder().encode(frame) else { return nil }
        if !restoring { displayed = archive }
        return bytes
    }

    func retire() {
        displayed = nil
    }

    /// Permanently detach this search even if a late callback still retains the transfer.
    func close() {
        retire()
        owner = nil
        query = ""
    }

    /// Consume a displayed selection and revalidate it without executing the restore.
    func resolve(_ bytes: Data, in current: Archive.Scope, query: String, restoring: Bool) -> Archive.Restore? {
        guard let displayed else { return nil }
        defer { retire() }
        guard !restoring, matches(current, query), bytes.count <= 96,
            let id = UUID(uuidString: String(decoding: bytes.suffix(36), as: UTF8.self)),
            bytes.elementsEqual("1|\(session.uuidString)|\(revision)|\(id.uuidString)".utf8)
        else { return nil }
        return owner?.libraryArchiveRestore(id, from: displayed, in: current, query: query)
    }
}
