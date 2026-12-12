import Foundation
import Security

struct VPNCredentialScope: Codable, Equatable, Sendable {
    let gateway: String
    let vpnProtocol: String
    let realm: String

    var isValid: Bool {
        guard gateway.utf8.count <= 2048, realm.utf8.count <= 1024,
            !gateway.unicodeScalars.contains(where: {
                CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0)
            }),
            !gateway.contains("\\"), !realm.utf8.contains(0),
            let url = URLComponents(string: gateway), url.url != nil,
            url.scheme == "https", let host = url.host, !host.isEmpty, !host.contains("%"),
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
            !url.path.contains("\\"), !url.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
            ["anyconnect", "gp", "nc", "pulse", "f5", "fortinet", "array"].contains(vpnProtocol)
        else { return false }
        let authority = gateway.dropFirst("https://".count).prefix { $0 != "/" }
        return url.port.map { (1...65535).contains($0) } ?? !authority.hasSuffix(":")
    }
}

public struct VPNLogin: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    public var description: String { "VPN login (redacted)" }
    public var debugDescription: String { description }

    public var isValid: Bool {
        (1...1024).contains(username.utf8.count) && (1...8192).contains(password.utf8.count)
            && !username.utf8.contains(0) && !password.utf8.contains(0)
    }
}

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
            kSecAttrService as String: "Aven.VPNLogin.v1",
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
