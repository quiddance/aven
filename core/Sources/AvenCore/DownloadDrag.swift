import Foundation

// An index write and the two lists that publish its result finish independently.
// A row from before a block, restart or removal must stay inert until its list catches up.
package struct DownloadDragGate {
    package enum List { case downloads, recent }

    private var writing: [String: Int] = [:]
    private var uncertain: Set<String> = []
    private var changed: [String: UInt64] = [:]
    private var downloads: UInt64 = 0
    private var recent: UInt64 = 0
    package private(set) var revision: UInt64 = 0

    package init() {}

    package mutating func begin(_ id: String) {
        // Batched writes may finish in a different order from their per-profile mutations.
        // Only a subsequent unambiguous write can restore trust in that row.
        if writing[id] == nil { uncertain.remove(id) } else { uncertain.insert(id) }
        writing[id, default: 0] += 1
    }

    package mutating func finish(_ id: String, succeeded: Bool) {
        guard let count = writing[id] else { return }
        writing[id] = count > 1 ? count - 1 : nil
        if !succeeded { uncertain.insert(id) }
        revision += 1
        changed[id] = revision
    }

    package mutating func published(_ list: List, at version: UInt64) -> Bool {
        guard version >= (list == .downloads ? downloads : recent) else { return false }
        switch list {
        case .downloads: downloads = version
        case .recent: recent = version
        }
        let caughtUp = min(downloads, recent)
        changed = changed.filter { $0.value > caughtUp }
        return true
    }

    // Native lists can have several independently paged views of one index.
    // Each page retains its own publication revision until it is replaced.
    package func current(_ id: String, at version: UInt64) -> Bool {
        version <= revision && writing[id] == nil && !uncertain.contains(id)
            && changed[id, default: 0] <= version
    }

    package func file(
        for row: DownloadRecord, in list: List, current: DownloadRecord?, hasAccess: Bool, pendingUpdate: Bool,
        acceptsPath: (String) -> Bool, readableIdentity: (String) -> String?
    ) -> String? {
        let version = list == .downloads ? downloads : recent
        guard hasAccess, !pendingUpdate, self.current(row.id, at: version),
            current == row, let path = row.previewPath(acceptsPath: acceptsPath),
            readableIdentity(path) == row.fileIdentity
        else { return nil }
        return path
    }
}
