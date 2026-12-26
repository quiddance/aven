#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CryptoKit
    import Foundation
    import Security

    enum ShareFailure: Error {
        case invalid, tooLarge, missingMedia, unavailable, busy, conflict
    }

    extension Data {
        var folioToken: String {
            base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }

        init(folioToken value: String) throws {
            let b64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            guard let data = Data(base64Encoded: b64 + String(repeating: "=", count: (4 - b64.utf8.count % 4) % 4)),
                data.folioToken == value
            else { throw ShareFailure.invalid }
            self = data
        }

        static func shareRandom() -> Data {
            SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        }
    }

    struct FolioContact: Codable, Equatable {
        let signer: String
        let recipient: String

        func code(for id: String, digest: String) -> String {
            let binding = ["folio-claim-v1", id, digest, signer, recipient].joined(separator: ":")
            return SHA256.hash(data: Data(binding.utf8)).prefix(5).map { String(format: "%02X", $0) }.joined()
        }

        // Eight base-32 symbols display all five bytes of the comparison code.
        func symbols(for id: String, digest: String) -> String {
            let alphabet = Array("🍎🍋🍇🍉🥕🍕🍩🍪🐶🐱🐸🐳🦋🐝🐢🐙🌵🌻🌈🌙🔥💎🎈🎁⚽🎸🚗🚀⛵🔑👑🔔")
            let value = UInt64(code(for: id, digest: digest), radix: 16)!
            return String((0..<8).map { alphabet[Int((value >> (35 - 5 * $0)) & 31)] })
        }

        var locator: String {
            get throws { try Data(SHA256.hash(data: Data(folioToken: signer))).folioToken }
        }

        func wrap(_ key: Data, for id: String) throws -> String {
            let peer = try P256.KeyAgreement.PublicKey(x963Representation: Data(folioToken: recipient))
            let ephemeral = P256.KeyAgreement.PrivateKey()
            let shared = try ephemeral.sharedSecretFromKeyAgreement(with: peer)
            let info = Data(("folio-key-v1:" + signer).utf8)
            let wrapping = shared.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: try Data(folioToken: id), sharedInfo: info, outputByteCount: 32)
            guard let box = try AES.GCM.seal(key, using: wrapping, authenticating: info).combined else {
                throw ShareFailure.invalid
            }
            return (ephemeral.publicKey.x963Representation + box).folioToken
        }
    }

    struct FolioShareDocument: Codable, Equatable {
        let title: String
        let drawing: Data
        let assets: [String: Data]
        var objectIDs: FolioObjectIDs?

        func fingerprint() throws -> Data {
            // Preserve saved schema 2 fingerprints. Larger media cannot have a
            // legacy base, so hash the bytes without expanding them into JSON.
            let large = assets.values.reduce(0) { $0 + $1.count } > 6 * 1024 * 1024
            let references = large ? assets.mapValues { "sha256." + Data(SHA256.hash(data: $0)).folioToken } : nil
            let value = try FolioCheckpoint.checkpoint(self, references: references)
            return Data(
                SHA256.hash(
                    data: try JSONSerialization.data(
                        withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])))
        }

        func seal(
            id: String, revision: Int, key: Data, actor: UUID = UUID(), previous: Self? = nil,
            manifest: FolioMediaManifest? = nil, prior: FolioMediaManifest? = nil
        ) throws -> String {
            let data = try FolioCheckpoint.encode(
                self, revision: revision, actor: actor, previous: previous, manifest: manifest, prior: prior)
            guard data.count <= 8_388_608 - 28 else { throw ShareFailure.tooLarge }
            let aad = Data("folio:v1:\(id):\(revision)".utf8)
            guard let box = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: aad).combined else {
                throw ShareFailure.invalid
            }
            return box.folioToken
        }

        @MainActor static func open(_ body: String, id: String, revision: Int, key: Data, cache: FolioAssetCache? = nil)
            throws -> Self
        {
            try FolioCheckpoint.decode(
                cleartext(body, id: id, revision: revision, key: key), revision: revision, cache: cache)
        }

        static func cleartext(_ body: String, id: String, revision: Int, key: Data) throws -> Data {
            let aad = Data("folio:v1:\(id):\(revision)".utf8)
            let box = try AES.GCM.SealedBox(combined: Data(folioToken: body))
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
        }
    }

    // Encrypted per-workspace journal. Labels and per-document secrets never enter
    // the browser workspace, a sync collection, or a visitor's invitation URL.
    struct FolioShareVault {
        struct Record: Codable {
            let id: String
            let key: Data
            let visibility: FolioSharing.Visibility
            var revision: Int
            var synced: Data?
            var pendingWrite: Data?
            var withdrawalPending: Bool?
            var pendingInstall: FolioReconciliation.Install?

            func canSync(saved: Bool = true) -> Bool {
                FolioReconciliation.canSync(
                    revision: revision, withdrawing: withdrawalPending == true, saved: saved)
            }
            var actor: UUID?
            var visitorNames: [String: String]?

            func nameKey(_ digest: String) -> SymmetricKey {
                HKDF<SHA256>.deriveKey(
                    inputKeyMaterial: SymmetricKey(data: key), salt: Data(digest.utf8),
                    info: Data("folio-name-v1".utf8), outputByteCount: 32)
            }

            func visitorName(_ invite: FolioSharing.Invite) -> String? {
                guard let contact = invite.contact, let sealed = invite.nameBox,
                    let data = try? Data(folioToken: sealed), data.count <= 156,
                    let box = try? AES.GCM.SealedBox(combined: data)
                else { return nil }
                let binding = ["folio-name-v1", id, invite.digest, contact.signer, contact.recipient].joined(
                    separator: ":")
                guard
                    let clear = try? AES.GCM.open(
                        box, using: nameKey(invite.digest), authenticating: Data(binding.utf8)),
                    let value = String(data: clear, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !value.isEmpty, value.count <= 32,
                    value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.union(.newlines).contains($0) })
                else { return nil }
                return value
            }
        }
        struct Journal: Codable {
            var documents = [UUID: Record]()
            var contacts = [UUID: NamedContact]()
        }
        struct NamedContact: Codable {
            let label: String
            let contact: FolioContact
        }
        let file: URL
        let key: (Bool) throws -> SymmetricKey
        // A separate typed file keeps collection receipts out of the Folio deletion guard.
        private func collections(at origin: URL) -> URL {
            let scope = Data(SHA256.hash(data: Data(origin.absoluteString.utf8))).folioToken
            return file.appendingPathExtension("collections").appendingPathExtension(scope)
        }

        func load() throws -> Journal { try read(file) ?? Journal() }
        func save(_ journal: Journal) throws { try write(journal, to: file) }
        func receipts(at origin: URL) throws -> [CollectionReceipt] { try read(collections(at: origin)) ?? [] }
        func saveReceipts(_ records: [CollectionReceipt], at origin: URL) throws {
            try write(records, to: collections(at: origin))
        }

        private func read<T: Decodable>(_ url: URL) throws -> T? {
            let files = FileManager.default
            do {
                guard
                    try files.attributesOfItem(atPath: url.deletingLastPathComponent().path)[.type]
                        as? FileAttributeType == .typeDirectory,
                    try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
                else { throw ShareFailure.invalid }
            } catch CocoaError.fileReadNoSuchFile { return nil }
            let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
            let data = try AES.GCM.open(box, using: key(false))
            return try JSONDecoder().decode(T.self, from: data)
        }

        private func write<T: Encodable>(_ value: T, to url: URL) throws {
            let directory = url.deletingLastPathComponent()
            let files = FileManager.default
            try files.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
            else { throw ShareFailure.invalid }
            let data = try JSONEncoder().encode(value)
            guard let sealed = try AES.GCM.seal(data, using: key(true)).combined else { throw ShareFailure.invalid }
            try sealed.write(to: url, options: .atomic)
        }
        static func local(in directory: URL) -> Self {
            let file = directory.appendingPathComponent(FolioLibrary.sharingJournal)
            let account = Data(SHA256.hash(data: Data(file.standardizedFileURL.path.utf8))).folioToken
            return Self(file: file) { create in
                #if AVEN_FOLIO_DISTRIBUTION
                    // A different deployment must never resume another service's shares.
                    guard let owner = FolioEndpoints.live, let viewer = FolioEndpoints.viewer else {
                        throw ShareFailure.unavailable
                    }
                    let context = Data((owner.absoluteString + "\n" + viewer.absoluteString).utf8)
                    let service = "space.aven.folio." + Data(SHA256.hash(data: context)).folioToken
                #else
                    let service = "space.aven.folio.preview"
                #endif
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                ]
                var result: CFTypeRef?
                let status = SecItemCopyMatching(
                    query.merging([kSecReturnData as String: true]) { _, v in v } as CFDictionary, &result)
                if status == errSecSuccess, let data = result as? Data, data.count == 32 {
                    return SymmetricKey(data: data)
                }
                guard status == errSecItemNotFound, create, !FileManager.default.fileExists(atPath: file.path)
                else { throw ShareFailure.unavailable }
                let data = Data.shareRandom()
                let attrs = query.merging([
                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                    kSecValueData as String: data,
                ]) { _, v in v }
                guard SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess else { throw ShareFailure.unavailable }
                return SymmetricKey(data: data)
            }
        }
    }
#endif
