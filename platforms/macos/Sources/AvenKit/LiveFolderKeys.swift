import AvenCore
import Foundation
import LocalAuthentication
import Security

protocol LiveFolderCredentialStorage: Sendable {
    func read(profile: UUID, source: LiveFolderSource) async throws -> LiveFolderCredential
    func write(_ credential: LiveFolderCredential, profile: UUID, source: LiveFolderSource) async throws
    func remove(profile: UUID, source: LiveFolderSource) async throws
}

actor LiveFolderKeys: LiveFolderCredentialStorage {
    private func query(profile: UUID, source: LiveFolderSource) throws -> [String: Any] {
        guard source.profileID == profile else { throw LiveFolderAPIError.credentials }
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BrowserDistribution.name() + ".LiveFolders.v1",
            kSecAttrAccount as String: profile.uuidString + ":" + source.connectionID.uuidString + ":"
                + source.service.rawValue + ":" + (source.site?.absoluteString ?? ""),
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: context,
        ]
    }

    func read(profile: UUID, source: LiveFolderSource) throws -> LiveFolderCredential {
        var query = try query(profile: profile, source: source)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
            let credential = try? JSONDecoder().decode(LiveFolderCredential.self, from: data)
        else { throw LiveFolderAPIError.credentials }
        return credential
    }

    func write(_ credential: LiveFolderCredential, profile: UUID, source: LiveFolderSource) throws {
        let query = try query(profile: profile, source: source)
        let data = try JSONEncoder().encode(credential)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var addition = query
            addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            addition[kSecValueData as String] = data
            guard SecItemAdd(addition as CFDictionary, nil) == errSecSuccess else {
                throw LiveFolderAPIError.credentials
            }
        } else if status != errSecSuccess {
            throw LiveFolderAPIError.credentials
        }
    }

    func remove(profile: UUID, source: LiveFolderSource) throws {
        let status = SecItemDelete(try query(profile: profile, source: source) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LiveFolderAPIError.credentials }
    }
}
