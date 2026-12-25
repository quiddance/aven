#if AVEN_FOLIO_SHARING && DEBUG
    import AvenCore
    import CryptoKit
    import Foundation

    /// Keep sealed chunks beside the encrypted replica for retry and offline rebase.
    /// A local keyed lookup lets repeated content reuse a randomly sealed object.
    struct FolioAssetCache {
        let vault: FolioShareVault
        let record: FolioShareVault.Record

        private var directory: URL {
            vault.file.deletingLastPathComponent().appendingPathComponent(record.id + ".assets")
        }
        private var safeDirectory: Bool {
            directory.resolvingSymlinksInPath().standardizedFileURL.path == directory.standardizedFileURL.path
        }
        private var key: SymmetricKey { SymmetricKey(data: record.key) }
        private var aad: Data { Data("folio:asset:v1:\(record.id)".utf8) }

        private func lookup(_ data: Data) -> URL {
            let digest = HMAC<SHA256>.authenticationCode(for: aad + Data(SHA256.hash(data: data)), using: key)
            return directory.appendingPathComponent("local-" + Data(digest).folioToken)
        }

        private func persist(_ bytes: Data, id: String, index: URL) throws {
            guard safeDirectory else { throw ShareFailure.invalid }
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try bytes.write(to: directory.appendingPathComponent(id), options: .atomic)
            try Data(id.utf8).write(to: index, options: .atomic)
        }

        // Never create files until the publication ID and key are durable.
        struct Pending {
            let manifest: FolioMediaManifest
            fileprivate var chunks: [URL: (id: String, bytes: Data)]
        }

        func save(_ pending: inout Pending) throws {
            for (index, chunk) in pending.chunks {
                try persist(chunk.bytes, id: chunk.id, index: index)
            }
            pending.chunks.removeAll()
        }

        func prepare(_ assets: [String: Data]) throws -> Pending {
            do {
                var chunks = [URL: (id: String, bytes: Data)]()
                let manifest = try FolioMediaManifest.prepare(assets) { data in
                    let index = lookup(data)
                    if let existing = chunks[index] { return existing.id }
                    if let id = try? String(contentsOf: index, encoding: .utf8),
                        let stored = try? load(id), try open(stored) == data
                    {
                        return id
                    }
                    guard let bytes = try AES.GCM.seal(data, using: key, authenticating: aad).combined
                    else { throw ShareFailure.invalid }
                    let id = Data(SHA256.hash(data: bytes)).folioToken
                    chunks[index] = (id, bytes)
                    return id
                }
                return Pending(manifest: manifest, chunks: chunks)
            } catch FolioMediaManifest.Failure.tooLarge { throw ShareFailure.tooLarge }
        }

        func load(_ id: String) throws -> Data {
            guard safeDirectory, try Data(folioToken: id).count == 32 else { throw ShareFailure.invalid }
            let file = directory.appendingPathComponent(id)
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            guard let bytes = try handle.read(upToCount: FolioMediaManifest.chunkSize + 29),
                bytes.count <= FolioMediaManifest.chunkSize + 28,
                Data(SHA256.hash(data: bytes)).folioToken == id
            else { throw ShareFailure.invalid }
            return bytes
        }

        private func open(_ bytes: Data) throws -> Data {
            try AES.GCM.open(.init(combined: bytes), using: key, authenticating: aad)
        }

        func receive(_ bytes: Data, id: String) throws {
            guard (29...(FolioMediaManifest.chunkSize + 28)).contains(bytes.count),
                Data(SHA256.hash(data: bytes)).folioToken == id
            else { throw ShareFailure.invalid }
            try persist(bytes, id: id, index: lookup(open(bytes)))
        }

        func resolve(_ manifest: FolioMediaManifest) throws -> [String: Data] {
            try manifest.assemble { try open(load($0)) }
        }

        func retire(keeping ids: [String]) {
            let keep = Set(ids)
            guard safeDirectory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
                return
            }
            for name in names where !keep.contains(name) {
                let token = name.hasPrefix("local-") ? String(name.dropFirst(6)) : name
                guard (try? Data(folioToken: token).count) == 32 else { continue }
                let file = directory.appendingPathComponent(name)
                if name.hasPrefix("local-"), let id = try? String(contentsOf: file, encoding: .utf8),
                    keep.contains(id)
                {
                    continue
                }
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }
#endif
