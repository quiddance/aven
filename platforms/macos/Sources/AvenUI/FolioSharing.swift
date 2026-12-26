#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CryptoKit
    import CAvenFolioOwner
    import Foundation

    extension TesseraProvider {
        func folioRequest(_ op: String, data: Data) async throws -> Data {
            let root = try Self.managedRoot()
            let limit = 12 * 1024 * 1024
            guard !data.isEmpty, data.count <= limit else { throw ShareFailure.tooLarge }
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let path = root.appendingPathComponent("identity.sqlite").path
            let job = data.withUnsafeBytes { bytes in
                aven_folio_request_v1(path, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            guard let job else { throw ShareFailure.unavailable }
            // Status is bounded to 32 invites and 64 grants. Only reads return a document.
            return try await receive(job, capacity: op == "status" ? 64 * 1024 : limit)
        }
    }

    @MainActor
    final class FolioSharing {
        typealias Visibility = FolioPublication.Visibility
        struct Member: Decodable, Equatable {
            let signer: String
            let recipient: String
            let editor: Bool
        }
        struct Invite: Decodable, Equatable {
            let signer: String?
            let recipient: String?
            let digest: String
            var nameBox: String?
            var contact: FolioContact? {
                guard let signer, let recipient else { return nil }
                return FolioContact(signer: signer, recipient: recipient)
            }
            let expires: Int
            let editor: Bool
        }
        struct Status: Decodable, Equatable {
            let revision: Int
            let allowsEditors: Bool
            let publicEdit: Bool
            let pending: [Invite]
            let grants: [Member]
        }
        typealias Download = FolioDownload
        private let library: FolioLibrary
        private let vault: FolioShareVault
        private let base: URL
        private let exchange: (String, Data) async throws -> Data
        private let accessible: () -> Bool
        private static var active = Set<URL>()

        init(
            library: FolioLibrary, base: URL, vault: FolioShareVault, accessible: @escaping () -> Bool,
            exchange: @escaping (String, Data) async throws -> Data
        ) {
            self.library = library; self.vault = vault; self.base = base; self.exchange = exchange;
            self.accessible = accessible
        }

        static func local(store: AvenStore) throws -> FolioSharing {
            guard !store.isPrivate, let library = store.folios, let base = FolioEndpoints.viewer else {
                throw ShareFailure.unavailable
            }
            return FolioSharing(
                library: library, base: base, vault: .local(in: library.directory),
                accessible: { [weak store] in
                    guard let store else { return false }
                    return !store.isPrivate && !store.isSpaceLocked(store.space.id)
                        && store.isProfileAccessible(store.selectedProfileID)
                }, exchange: { try await TesseraProvider().folioRequest($0, data: $1) })
        }

        private func request(_ op: String, _ id: String, _ fields: [String: Any] = [:]) async throws -> Data {
            guard accessible() else { throw ShareFailure.unavailable }
            let data = try JSONSerialization.data(
                withJSONObject: fields.merging(["op": op, "id": id]) { _, new in new })
            let response = try await exchange(op, data)
            guard accessible() else { throw ShareFailure.unavailable }
            return response
        }

        private func link(_ id: String, fragment: String? = nil) throws -> URL {
            let url = base.appendingPathComponent("view").appendingPathComponent(id)
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.fragment = fragment
            guard let result = parts?.url else { throw ShareFailure.invalid }
            return result
        }

        private func lock() throws {
            guard accessible() else { throw ShareFailure.unavailable }
            guard Self.active.insert(vault.file).inserted else { throw ShareFailure.busy }
        }
        private func unlock() { Self.active.remove(vault.file) }

        private func record(_ local: UUID) throws -> FolioShareVault.Record {
            guard let record = try publication(local), record.withdrawalPending != true else {
                throw ShareFailure.unavailable
            }
            return record
        }

        private func references(_ session: FolioSession) throws -> [String: FolioMedia] {
            var items = [String: FolioMedia]()
            for item in session.status.media.values where item.kind.local {
                guard item.kind == .page || !item.source.lowercased().hasSuffix(".foliolink"),
                    items[item.source] == nil || items[item.source]?.kind == item.kind
                else { throw ShareFailure.invalid }
                items[item.source] = item
            }
            return items
        }

        func sanitized(_ document: FolioShareDocument) throws -> FolioShareDocument {
            guard let canvas = FolioSession(document.drawing) else { throw ShareFailure.invalid }
            let items = try references(canvas)
            guard Set(items.keys) == Set(document.assets.keys) else { throw ShareFailure.invalid }
            var assets = document.assets
            for (name, item) in items where item.kind == .page {
                if let page = assets[name] { assets[name] = try FolioLinkCache.pagePreview(page) }
            }
            return FolioShareDocument(
                title: document.title, drawing: document.drawing, assets: assets, objectIDs: document.objectIDs)
        }

        func snapshot(_ local: UUID, legacy: Bool = false) throws -> FolioShareDocument {
            guard accessible(), let entry = library.entry(local), !library.unsaved.contains(local),
                let session = FolioSession(entry.drawing)
            else { throw ShareFailure.invalid }
            var assets = [String: Data]()
            var remaining = FolioMediaManifest.maxBytes
            for item in try references(session).values {
                guard let file = item.file(in: library.mediaDirectory(local)) else { throw ShareFailure.missingMedia }
                let stream = try FileHandle(forReadingFrom: file)
                defer { try? stream.close() }
                let limit = item.kind == .page ? 12 * 1024 * 1024 : remaining
                guard remaining > 0, let raw = try stream.read(upToCount: limit + 1), raw.count <= limit
                else { throw ShareFailure.tooLarge }
                let bytes = item.kind == .page && !legacy ? try FolioLinkCache.pagePreview(raw) : raw
                guard bytes.count <= remaining else { throw ShareFailure.tooLarge }
                assets[item.source] = bytes
                remaining -= bytes.count
            }
            return FolioShareDocument(
                title: entry.title, drawing: entry.drawing, assets: assets, objectIDs: entry.objectIDs)
        }

        private func upload(_ manifest: FolioMediaManifest, cache: FolioAssetCache, prior: FolioMediaManifest? = nil)
            async throws
        {
            struct Probe: Decodable { let stored: Bool }
            let active = Set(prior?.digests ?? [])
            for id in manifest.digests where !active.contains(id) {
                try Task.checkCancellation()
                let probe = try await request("publish", cache.record.id, ["stage": id])
                if try JSONDecoder().decode(Probe.self, from: probe).stored { continue }
                let result = try await request(
                    "publish", cache.record.id, ["stage": id, "body": cache.load(id).folioToken])
                guard try JSONDecoder().decode(Probe.self, from: result).stored else { throw ShareFailure.unavailable }
            }
            try Task.checkCancellation()
        }

        func publish(_ local: UUID, visibility: Visibility) async throws -> URL {
            try lock(); defer { unlock() }
            try library.persistIDs(local)
            return try link(await startPublication(local, visibility: visibility))
        }

        func publication(_ local: UUID) throws -> FolioShareVault.Record? {
            guard accessible() else { throw ShareFailure.unavailable }
            return try vault.load().documents[local]
        }

        func frame(_ local: UUID, canvas: FolioSession) -> FolioShareDocument? {
            guard accessible(), !library.unsaved.contains(local), let entry = library.entry(local),
                entry.drawing == canvas.drawing,
                let ids = entry.objectIDs, let drawing = canvas.displayedDrawing()
            else { return nil }
            return FolioShareDocument(title: entry.title, drawing: drawing, assets: [:], objectIDs: ids)
        }

        func live(_ local: UUID) async throws -> FolioRelay {
            let doc = try record(local)
            guard doc.revision > 0 else { throw ShareFailure.unavailable }
            let response = try await request("live", doc.id)
            guard try record(local).id == doc.id else { throw ShareFailure.unavailable }
            return try FolioRelay(viewer: base, record: doc, response: response, accessible: accessible)
        }

        func publicURL(_ local: UUID) throws -> URL {
            let doc = try record(local)
            guard doc.visibility != .invite, doc.revision > 0 else { throw ShareFailure.invalid }
            return try link(doc.id)
        }

        func setPublicEditing(_ local: UUID, enabled: Bool) async throws {
            _ = try await request("publicAccess", record(local).id, ["editor": enabled])
        }

        func status(_ local: UUID) async throws -> Status {
            let doc = try record(local)
            return try JSONDecoder().decode(Status.self, from: await request("status", doc.id))
        }

        func update(_ local: UUID) async throws {
            try lock(); defer { unlock() }
            try await updatePublication(local)
        }

        /// Download into a candidate only. A collaborator cannot overwrite local changes.
        func download(_ local: UUID) async throws -> Download {
            struct Wire: Decodable { let revision: Int; let body: String }
            let doc = try record(local)
            let wire = try JSONDecoder().decode(Wire.self, from: await request("read", doc.id))
            guard wire.revision >= doc.revision else { throw ShareFailure.conflict }
            let clear = try FolioShareDocument.cleartext(wire.body, id: doc.id, revision: wire.revision, key: doc.key)
            let manifest = try FolioCheckpoint.manifest(clear)
            let cache = FolioAssetCache(vault: vault, record: doc)
            struct Chunk: Decodable { let body: String }
            for id in manifest?.digests ?? [] where (try? cache.load(id)) == nil {
                let bytes = try await request("asset", doc.id, ["digest": id])
                try cache.receive(Data(folioToken: JSONDecoder().decode(Chunk.self, from: bytes).body), id: id)
            }
            let incoming = try FolioCheckpoint.decode(clear, revision: wire.revision, cache: cache)
            guard let session = FolioSession(incoming.drawing), incoming.title.utf8.count <= 4096,
                try Set(references(session).keys) == Set(incoming.assets.keys)
            else { throw ShareFailure.invalid }
            return Download(
                body: wire.body, id: doc.id, digest: Data(SHA256.hash(data: Data(wire.body.utf8))), document: incoming,
                manifest: manifest,
                revision: wire.revision)
        }

        func keepBoth(_ local: UUID, publication: String, revision: Int) async throws -> UUID {
            try lock(); defer { unlock() }
            return try await preserveBoth(local, publication: publication, revision: revision)
        }

        func invite(_ local: UUID, editor: Bool) async throws -> URL {
            let doc = try record(local)
            let token = Data.shareRandom()
            let digest = Data(SHA256.hash(data: token)).folioToken
            let key = doc.nameKey(digest).withUnsafeBytes { Data($0).folioToken }
            _ = try await request("invite", doc.id, ["digest": digest, "editor": editor])
            return try link(doc.id, fragment: "invite=" + token.folioToken + "&nameKey=" + key)
        }
        func cancel(_ local: UUID, digest: String) async throws {
            _ = try await request("cancel", record(local).id, ["digest": digest])
        }

        func approve(_ local: UUID, invite: Invite, remember: Bool) async throws {
            try lock(); defer { unlock() }
            let doc = try record(local)
            guard let contact = invite.contact, Double(invite.expires) > Date().timeIntervalSince1970 else {
                throw ShareFailure.invalid
            }
            try await grant(doc, contact: contact, editor: invite.editor, digest: invite.digest)
            let name = doc.visitorName(invite)
            guard remember || name != nil else { return }
            var journal = try vault.load()
            if let name {
                var names = doc.visitorNames ?? [:]
                names[contact.signer] = name
                journal.documents[local]?.visitorNames = names
            }
            if remember {
                let label = name ?? "Guest · \(contact.signer.suffix(6))"
                journal.contacts[UUID()] = .init(label: label, contact: contact)
            }
            try vault.save(journal)
        }

        private func grant(_ doc: FolioShareVault.Record, contact: FolioContact, editor: Bool, digest: String? = nil)
            async throws
        {
            var args: [String: Any] = [
                "signer": contact.signer, "recipient": contact.recipient, "editor": editor,
                "envelope": try contact.wrap(doc.key, for: doc.id),
            ]
            args["digest"] = digest
            _ = try await request("grant", doc.id, args)
        }

        func contacts() throws -> [UUID: FolioShareVault.NamedContact] {
            guard accessible() else { throw ShareFailure.unavailable }
            return try vault.load().contacts
        }

        func inviteAgain(_ local: UUID, contactID: UUID, editor: Bool) async throws -> URL {
            let doc = try record(local)
            guard let contact = try contacts()[contactID]?.contact else { throw ShareFailure.invalid }
            try await grant(doc, contact: contact, editor: editor)
            return try link(doc.id, fragment: "contact=" + contact.locator)
        }

        func revoke(_ local: UUID, signer: String) async throws {
            try lock(); defer { unlock() }
            _ = try await request("revoke", record(local).id, ["signer": signer])
            var journal = try vault.load()
            if journal.documents[local]?.visitorNames?.removeValue(forKey: signer) != nil {
                try vault.save(journal)
            }
        }

        func makePrivate(_ local: UUID) async throws {
            let expected = try publication(local)?.id
            for _ in 0..<100 where Self.active.contains(vault.file) {
                try await Task.sleep(for: .milliseconds(50))
            }
            try lock(); defer { unlock() }
            try await withdrawPublication(local, expected: expected)
        }
    }

    extension FolioReplica: FolioPublicationReplica {}

    extension FolioSharing: FolioPublicationHost {
        func loadJournal() throws -> FolioShareVault.Journal { try vault.load() }
        func saveJournal(_ journal: FolioShareVault.Journal) throws { try vault.save(journal) }
        func newPublication(_ visibility: Visibility) -> FolioPublication {
            .init(id: Data.shareRandom().folioToken, key: .shareRandom(), visibility: visibility, revision: 0)
        }
        func replica(for record: FolioPublication) -> FolioReplica { FolioReplica(vault: vault, record: record) }
        func retireAssets(_ record: FolioPublication, keeping ids: [String]) {
            FolioAssetCache(vault: vault, record: record).retire(keeping: ids)
        }

        func saved(_ local: UUID) -> Bool { !library.unsaved.contains(local) }
        func modified(_ local: UUID) -> Date? { library.entry(local)?.modified }
        func generation(_ local: UUID) -> UUID { library.generation(local) }
        func fingerprint(_ document: FolioShareDocument) throws -> Data { try document.fingerprint() }
        func rebase(_ current: FolioShareDocument, from base: FolioShareDocument, onto head: FolioShareDocument) throws
            -> FolioShareDocument
        {
            try FolioCheckpoint.rebase(current, from: base, onto: head)
        }
        func duplicate(_ local: UUID) throws -> UUID { try library.duplicate(local) }
        func replace(_ local: UUID, with next: FolioShareDocument) throws {
            try library.installShared(local, title: next.title, drawing: next.drawing, objectIDs: next.objectIDs)
        }
        func installMedia(_ next: FolioShareDocument, for local: UUID) throws {
            guard let session = FolioSession(next.drawing),
                Set(session.status.media.values.filter { $0.kind.local }.map(\.source)) == Set(next.assets.keys)
            else { throw ShareFailure.invalid }
            if !next.assets.isEmpty {
                let directory = library.mediaDirectory(local)
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                guard directory.resolvingSymlinksInPath().standardizedFileURL.path == directory.standardizedFileURL.path
                else { throw ShareFailure.invalid }
                for (name, bytes) in next.assets {
                    let parts = name.split(separator: ".", omittingEmptySubsequences: false)
                    guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil,
                        (1...12).contains(parts[1].count),
                        parts[1].allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter) })
                    else { throw ShareFailure.invalid }
                    let file = directory.appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath: file.path) {
                        let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                        guard file.resolvingSymlinksInPath().path == file.path,
                            properties.isRegularFile == true, let size = properties.fileSize,
                            size <= FolioMediaManifest.maxBytes
                        else { throw ShareFailure.conflict }
                        let current = try Data(contentsOf: file)
                        if current != bytes {
                            guard
                                session.status.media.values.contains(where: { $0.source == name && $0.kind == .page }),
                                try FolioLinkCache.pagePreview(current) == FolioLinkCache.pagePreview(bytes)
                            else { throw ShareFailure.conflict }
                        }
                    } else {
                        try bytes.write(to: file, options: .withoutOverwriting)
                    }
                }
            }
        }

        func prepare(_ document: FolioShareDocument, record: FolioPublication, actor: UUID, previous: Download?) throws
            -> FolioUpload
        {
            let cache = FolioAssetCache(vault: vault, record: record)
            var pending = try cache.prepare(document.assets)
            let manifest = pending.manifest
            let prior = previous?.manifest
            let body = try document.seal(
                id: record.id, revision: record.revision + 1, key: record.key, actor: actor,
                previous: previous?.document,
                manifest: manifest, prior: prior)
            return FolioUpload(body: body, assets: manifest.digests) {
                try cache.save(&pending)
                try await self.upload(manifest, cache: cache, prior: prior)
            }
        }

        func sendFirst(_ upload: FolioUpload, record: FolioPublication) async throws {
            var args: [String: Any] = [
                "body": upload.body, "assets": upload.assets, "editor": record.visibility == .publicEdit,
            ]
            if record.visibility != .invite { args["publicKey"] = record.key.folioToken }
            _ = try await request("publish", record.id, args)
        }
        func digest(_ body: String) -> Data { Data(SHA256.hash(data: Data(body.utf8))) }
        func write(_ upload: FolioUpload, record: FolioPublication) async throws -> Int {
            let reply = try await request(
                "write", record.id, ["body": upload.body, "revision": record.revision, "assets": upload.assets])
            struct Ack: Decodable { let revision: Int }
            return try JSONDecoder().decode(Ack.self, from: reply).revision
        }
        func receipt(_ id: String, revision: Int) async throws -> Data {
            struct Receipt: Decodable { let digest: String }
            let reply = try await request("receipt", id, ["revision": revision])
            return try Data(folioToken: JSONDecoder().decode(Receipt.self, from: reply).digest)
        }
        func unshare(_ id: String) async throws { _ = try await request("unshare", id) }
        func canApply(_ local: UUID) -> Bool { FolioLive.canApply(local) }
        func confirmed(_ record: FolioPublication, document: FolioShareDocument) {
            FolioLive.confirmed(record, document: document)
        }
        func stop(_ id: String) { FolioLive.stop(publication: id) }
        func schedule(_ local: UUID) {
            FolioApprovals.monitor(for: library.directory, id: local).schedule(self, id: local)
        }
    }

    extension FolioSharing: CollectionTransport {
        var collectionOrigin: URL { base }

        func receipts() throws -> [CollectionReceipt] {
            guard accessible() else { throw ShareFailure.unavailable }
            return try vault.receipts(at: base)
        }

        func saveReceipts(_ records: [CollectionReceipt]) throws {
            guard accessible() else { throw ShareFailure.unavailable }
            try vault.saveReceipts(records, at: base)
        }

        func newID() -> String { Data.shareRandom().folioToken }
        func fingerprint(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

        private func context(_ id: String) -> Data { Data("collection:v1:\(id):1".utf8) }

        func sendSnapshot(_ data: Data, id: String) async throws {
            let key = Data.shareRandom()
            guard
                let body = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: context(id)).combined
            else { throw ShareFailure.invalid }
            let reply = try await request(
                "publish", id,
                [
                    "body": body.folioToken, "publicKey": key.folioToken, "assets": [String](), "editor": false,
                ])
            struct Ack: Decodable { let revision: Int }
            guard try JSONDecoder().decode(Ack.self, from: reply).revision == 1 else { throw ShareFailure.conflict }
        }

        func withdrawSnapshot(_ id: String) async throws { _ = try await request("unshare", id) }

        func ownedSnapshot(_ id: String) async throws -> CollectionDocument {
            try openCollection(await request("read", id), id: id)
        }

        private func openCollection(_ bytes: Data, id: String) throws -> CollectionDocument {
            struct Wire: Decodable {
                let publicKey: String
                let body: String
                let revision: Int
            }
            let wire = try JSONDecoder().decode(Wire.self, from: bytes)
            let key = try Data(folioToken: wire.publicKey)
            let body = try Data(folioToken: wire.body)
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
            base.appendingPathComponent("collection").appendingPathComponent(id)
        }

        static func collectionID(_ url: URL, origin: URL?) -> String? {
            let id = url.lastPathComponent
            guard let origin, id.utf8.count == 43, (try? Data(folioToken: id))?.count == 32,
                url.absoluteString
                    == origin.appendingPathComponent("collection").appendingPathComponent(id).absoluteString
            else { return nil }
            return id
        }

        func publishCollection(_ doc: CollectionDocument, current: () -> Bool) async throws -> URL {
            try lock(); defer { unlock() }
            let id = try await publishSnapshot(doc, current: current)
            guard accessible(), current() else { throw ShareFailure.unavailable }
            return collectionURL(id)
        }

        func revokeCollection(_ id: String) async throws {
            try lock(); defer { unlock() }
            try await revokeSnapshot(id)
        }

        func readCollection(_ url: URL) async throws -> CollectionDocument {
            guard accessible(), let id = Self.collectionID(url, origin: base) else { throw ShareFailure.invalid }
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 12
            let session = URLSession(configuration: config, delegate: FolioNoRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let endpoint = base.appendingPathComponent("f").appendingPathComponent(id)
            let (bytes, response) = try await session.bytes(from: endpoint)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ShareFailure.unavailable }
            var data = Data()
            for try await byte in bytes {
                guard data.count < CollectionDocument.maxBytes * 2 else { throw ShareFailure.tooLarge }
                data.append(byte)
            }
            guard accessible() else { throw ShareFailure.unavailable }
            return try openCollection(data, id: id)
        }
    }
#endif
