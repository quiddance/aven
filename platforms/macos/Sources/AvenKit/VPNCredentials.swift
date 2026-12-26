import AvenCore
import Foundation
import Security

typealias VPNCredentialScope = AvenCore.VPNCredentialScope
public typealias VPNLogin = AvenCore.VPNLogin

struct VPNStoredLogin: Equatable, Sendable {
    let scope: VPNCredentialScope
    let login: VPNLogin
}

protocol VPNCredentialStorage: Sendable {
    func read(_ connectionID: UUID) async throws -> VPNStoredLogin?
    func save(_ login: VPNLogin, connectionID: UUID, scope: VPNCredentialScope) async throws
    func remove(_ connectionID: UUID) async throws
}

private struct VPNCredentialRecord: Codable {
    let version: Int
    let connectionID: UUID
    let scope: VPNCredentialScope
    let username: String
    let password: String
}

enum VPNCredentialError: LocalizedError {
    case invalid, unavailable, rejected

    var errorDescription: String? {
        switch self {
        case .invalid: "The VPN login or connection settings are invalid."
        case .unavailable: "The VPN login could not be accessed in Keychain."
        case .rejected: "The saved VPN login was rejected. Edit the connection to update it, then connect again."
        }
    }
}

actor KeychainVPNCredentials: VPNCredentialStorage {
    private static func query(_ connectionID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BrowserDistribution.name() + ".VPNLogin.v1",
            kSecAttrAccount as String: connectionID.uuidString,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
    }

    static func encode(_ login: VPNLogin, connectionID: UUID, scope: VPNCredentialScope) throws -> Data {
        guard login.isValid, scope.isValid else { throw VPNCredentialError.invalid }
        return try JSONEncoder().encode(
            VPNCredentialRecord(
                version: 1, connectionID: connectionID, scope: scope, username: login.username,
                password: login.password))
    }

    static func decode(_ data: Data, connectionID: UUID, scope: VPNCredentialScope) throws -> VPNLogin? {
        guard scope.isValid else { throw VPNCredentialError.invalid }
        let saved = try decodeRecord(data, connectionID: connectionID)
        return saved?.scope == scope ? saved?.login : nil
    }

    private static func decodeRecord(_ data: Data, connectionID: UUID) throws -> VPNStoredLogin? {
        guard data.count <= 131072,
            let record = try? JSONDecoder().decode(VPNCredentialRecord.self, from: data), record.version == 1
        else { throw VPNCredentialError.unavailable }
        guard record.connectionID == connectionID else { return nil }
        let login = VPNLogin(username: record.username, password: record.password)
        guard login.isValid, record.scope.isValid else { throw VPNCredentialError.unavailable }
        return VPNStoredLogin(scope: record.scope, login: login)
    }

    func read(_ connectionID: UUID) throws -> VPNStoredLogin? {
        var query = Self.query(connectionID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw VPNCredentialError.unavailable }
        return try Self.decodeRecord(data, connectionID: connectionID)
    }

    func save(_ login: VPNLogin, connectionID: UUID, scope: VPNCredentialScope) throws {
        let data = try Self.encode(login, connectionID: connectionID, scope: scope)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let query = Self.query(connectionID)
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw VPNCredentialError.unavailable }
        let item = query.merging(attributes) { _, value in value }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw VPNCredentialError.unavailable }
    }

    func remove(_ connectionID: UUID) throws {
        let status = SecItemDelete(Self.query(connectionID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VPNCredentialError.unavailable }
    }
}
