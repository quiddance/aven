import AvenCore
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// One key per local profile. Losing access to a key must never create a replacement over existing data.
struct LocalVaultStorage: ProfileVaultStorage {
    let directory: URL
    var key: @Sendable (UUID, Bool) throws -> SymmetricKey = { try Self.deviceKey($0, create: $1) }

    private static func deviceKey(_ profile: UUID, create: Bool) throws -> SymmetricKey {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BrowserDistribution.name() + ".ProfileVault.v1",
            kSecAttrAccount as String: profile.uuidString,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: context,
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard create, status == errSecItemNotFound else { throw ProfileVaultError.unavailable }
        let key = SymmetricKey(size: .bits256)
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ProfileVaultError.unavailable }
        return key
    }

    private func file(_ profile: UUID) -> URL { directory.appendingPathComponent(profile.uuidString + ".vault") }

    func read(_ profile: UUID) throws -> Data? {
        let sealed: Data
        do { sealed = try Data(contentsOf: file(profile)) } catch CocoaError.fileReadNoSuchFile { return nil }
        return try AES.GCM.open(
            AES.GCM.SealedBox(combined: sealed), using: key(profile, false),
            authenticating: Data(profile.uuidString.utf8))
    }

    // An empty marker lets ordinary browsing skip opening the vault, even on first launch.
    // The marker never authorizes a deletion. Only a pending receipt inside the archive can.
    private func marker(_ profile: UUID) -> URL { file(profile).appendingPathExtension("pending") }

    func mayHaveRemovals(_ profile: UUID) -> Bool {
        FileManager.default.fileExists(atPath: marker(profile).path)
    }

    func markPending(_ profile: UUID) throws {
        if !mayHaveRemovals(profile) { try Data().write(to: marker(profile), options: .atomic) }
    }

    func write(_ data: Data, profile: UUID, hasPendingRemovals: Bool) throws {
        let destination = file(profile)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encryptionKey = try key(profile, !FileManager.default.fileExists(atPath: destination.path))
        guard
            let sealed = try AES.GCM.seal(data, using: encryptionKey, authenticating: Data(profile.uuidString.utf8))
                .combined
        else { throw ProfileVaultError.unavailable }
        // Order both writes so an interruption can only leave an extra marker.
        if hasPendingRemovals { try markPending(profile) }
        try sealed.write(to: destination, options: .atomic)
        if !hasPendingRemovals && mayHaveRemovals(profile) {
            try? FileManager.default.removeItem(at: marker(profile))
        }
    }
}
