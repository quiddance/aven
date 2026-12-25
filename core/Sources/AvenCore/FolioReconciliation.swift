import Foundation

/// Compare authenticated checkpoint fingerprints after resolving any pending receipt.
/// A restart can leave the working file ahead of the journal.
package enum FolioReconciliation: Equatable {
    case unchanged, upload, install, merge, conflict

    package static func decide(
        baseRevision: Int, remoteRevision: Int, base: Data?, local: Data, remote: Data
    ) -> Self {
        guard baseRevision > 0, remoteRevision >= baseRevision else { return .conflict }
        if remoteRevision == baseRevision {
            guard remote == base else { return .conflict }
            return local == remote ? .unchanged : .upload
        }
        if local == remote { return .unchanged }
        guard let base else { return .conflict }
        return local == base ? .install : .merge
    }

    /// Stored before replacing a working file. Only a known old file or the
    /// intended replacement can be reconciled without an owner decision.
    package struct Install: Codable {
        package enum Result { case original, installed, conflict }
        package let revision: Int
        package let head: Data
        private let original: Data
        private let modified: Date
        private let replacement: Data

        package init(revision: Int, head: Data, original: Data, modified: Date, replacement: Data) {
            self.revision = revision
            self.head = head
            self.original = original
            self.modified = modified
            self.replacement = replacement
        }

        package func result(local: Data, modified: Date) -> Result {
            if local == replacement { return .installed }
            if local == original && modified == self.modified { return .original }
            return .conflict
        }
    }

    /// A withdrawal is durable before it is sent. A lost reply must never restart uploads.
    package static func canSync(revision: Int, withdrawing: Bool, saved: Bool) -> Bool {
        revision > 0 && !withdrawing && saved
    }
}
