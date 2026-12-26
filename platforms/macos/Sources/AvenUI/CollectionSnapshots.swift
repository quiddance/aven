#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CryptoKit
    import Foundation

    extension SnapshotVault {
        // A separate typed file keeps collection receipts out of the Folio deletion guard.
        private func collections(at origin: URL) -> URL {
            let scope = Data(SHA256.hash(data: Data(origin.absoluteString.utf8))).snapshotToken
            return file.appendingPathExtension("collections").appendingPathExtension(scope)
        }

        func receipts(at origin: URL) throws -> [CollectionReceipt] { try read(collections(at: origin)) ?? [] }
        func saveReceipts(_ records: [CollectionReceipt], at origin: URL) throws {
            try write(records, to: collections(at: origin))
        }
    }

    @MainActor
    struct CollectionSnapshots: CollectionTransport {
        let transport: WorkspaceSnapshots

        static func local(store: AvenStore) throws -> Self {
            Self(transport: try .local(store: store))
        }

        var collectionOrigin: URL { transport.base }

        func receipts() throws -> [CollectionReceipt] {
            guard transport.accessible() else { throw ShareFailure.unavailable }
            return try transport.vault.receipts(at: collectionOrigin)
        }

        func saveReceipts(_ records: [CollectionReceipt]) throws {
            guard transport.accessible() else { throw ShareFailure.unavailable }
            try transport.vault.saveReceipts(records, at: collectionOrigin)
        }

        func newID() -> String { Data.shareRandom().snapshotToken }
        func fingerprint(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

        private func context(_ id: String) -> Data { Data("collection:v1:\(id):1".utf8) }

        func sendSnapshot(_ data: Data, id: String) async throws {
            let key = Data.shareRandom()
            guard
                let body = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: context(id)).combined
            else { throw ShareFailure.invalid }
            let reply = try await transport.request(
                "publish", id,
                [
                    "body": body.snapshotToken, "publicKey": key.snapshotToken, "assets": [String](), "editor": false,
                ])
            struct Ack: Decodable { let revision: Int }
            guard try JSONDecoder().decode(Ack.self, from: reply).revision == 1 else { throw ShareFailure.conflict }
        }

        func withdrawSnapshot(_ id: String) async throws { _ = try await transport.request("unshare", id) }

        func ownedSnapshot(_ id: String) async throws -> CollectionDocument {
            try openCollection(await transport.request("read", id), id: id)
        }

        private func openCollection(_ bytes: Data, id: String) throws -> CollectionDocument {
            struct Wire: Decodable {
                let publicKey: String
                let body: String
                let revision: Int
            }
            let wire = try JSONDecoder().decode(Wire.self, from: bytes)
            let key = try Data(snapshotToken: wire.publicKey)
            let body = try Data(snapshotToken: wire.body)
            guard wire.revision == 1, key.count == 32, body.count <= CollectionDocument.maxBytes + 28
            else { throw ShareFailure.invalid }
            let clear = try AES.GCM.open(
                AES.GCM.SealedBox(combined: body), using: SymmetricKey(data: key),
                authenticating: context(id))
            let doc = try JSONDecoder().decode(CollectionDocument.self, from: clear)
            guard doc.isValid else { throw ShareFailure.invalid }
            return doc
        }

        func collectionURL(_ id: String) -> URL {
            CollectionDocument.viewerURL(id, origin: collectionOrigin)
        }

        func publishCollection(_ doc: CollectionDocument, current: () -> Bool) async throws -> URL {
            try transport.lock(); defer { transport.unlock() }
            let id = try await publishSnapshot(doc, current: current)
            guard transport.accessible(), current() else { throw ShareFailure.unavailable }
            return collectionURL(id)
        }

        func revokeCollection(_ id: String) async throws {
            try transport.lock(); defer { transport.unlock() }
            try await revokeSnapshot(id)
        }

        func readCollection(_ url: URL) async throws -> CollectionDocument {
            guard transport.accessible(), let id = CollectionDocument.collectionID(url, origin: collectionOrigin) else {
                throw ShareFailure.invalid
            }
            let data = try await transport.publicSnapshot(id, limit: CollectionDocument.maxBytes * 2)
            return try openCollection(data, id: id)
        }
    }
#endif
