#if AVEN_FOLIO_SHARING && DEBUG
    import CryptoKit
    import Foundation

    // Keep large checkpoints out of the frequently read credentials journal.
    // Each file is already sealed for exactly one publication and revision.
    struct FolioReplica {
        let vault: FolioShareVault
        let record: FolioShareVault.Record

        private func file(_ revision: Int) -> URL {
            vault.file.deletingLastPathComponent().appendingPathComponent(record.id + ".base-" + String(revision))
        }

        var hasBase: Bool { FileManager.default.fileExists(atPath: file(record.revision).path) }

        func stage(_ body: String, at revision: Int) throws {
            try Data(body.utf8).write(to: file(revision), options: .atomic)
        }

        @MainActor func load(_ revision: Int, digest: Data? = nil) throws -> FolioShareDocument {
            guard let bytes = try? Data(contentsOf: file(revision)), bytes.count <= 12 * 1024 * 1024,
                digest == nil || digest == Data(SHA256.hash(data: bytes))
            else { throw ShareFailure.conflict }
            return try FolioShareDocument.open(
                String(decoding: bytes, as: UTF8.self), id: record.id, revision: revision, key: record.key,
                cache: FolioAssetCache(vault: vault, record: record))
        }

        func retire(before revision: Int) {
            // Never retire recovery inputs before the journal has advanced.
            for n in [record.revision, record.revision + 1] where n < revision {
                try? FileManager.default.removeItem(at: file(n))
            }
        }
    }
#endif
