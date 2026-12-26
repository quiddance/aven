#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CryptoKit
    import Foundation
    import Security

    extension Data {
        static func shareRandom() -> Data {
            SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        }
    }

    struct SnapshotVault: SnapshotStorage {
        let file: URL
        let key: (Bool) throws -> SymmetricKey

        func read<T: Decodable>(_ url: URL) throws -> T? {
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

        func write<T: Encodable>(_ value: T, to url: URL) throws {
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
            let account = Data(SHA256.hash(data: Data(file.standardizedFileURL.path.utf8))).snapshotToken
            return Self(file: file) { create in
                #if AVEN_FOLIO_DISTRIBUTION
                    // A different deployment must never resume another service's shares.
                    guard let owner = FolioEndpoints.live, let viewer = FolioEndpoints.viewer else {
                        throw ShareFailure.unavailable
                    }
                    let context = Data((owner.absoluteString + "\n" + viewer.absoluteString).utf8)
                    let service = "space.aven.folio." + Data(SHA256.hash(data: context)).snapshotToken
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
