import Foundation

package struct VPNCredentialScope: Codable, Equatable, Sendable {
    package let gateway: String
    package let vpnProtocol: String
    package let realm: String

    package init(gateway: String, vpnProtocol: String, realm: String) {
        self.gateway = gateway
        self.vpnProtocol = vpnProtocol
        self.realm = realm
    }

    package var isValid: Bool {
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

package struct VPNHelperConfiguration: Encodable, Sendable {
    package let gateway: String
    package let `protocol`: String
    package let disableUDP: Bool
    package var keepAlive: Bool = false

    package init(gateway: String, protocol name: String, disableUDP: Bool, keepAlive: Bool = false) {
        self.gateway = gateway
        self.protocol = name
        self.disableUDP = disableUDP
        self.keepAlive = keepAlive
    }

    package var isValid: Bool {
        VPNCredentialScope(gateway: gateway, vpnProtocol: `protocol`, realm: "").isValid
    }
}

public struct VPNConnection: Codable, Equatable, Identifiable, Sendable {
    public enum Service: String, Codable, CaseIterable, Identifiable, Sendable {
        case anyconnect, gp, nc, pulse, f5, fortinet, array
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .anyconnect: "Cisco AnyConnect"
            case .gp: "GlobalProtect"
            case .nc: "Juniper Network Connect"
            case .pulse: "Pulse / Ivanti"
            case .f5: "F5 BIG-IP"
            case .fortinet: "Fortinet"
            case .array: "Array Networks"
            }
        }
    }
    public var id: UUID
    public var revision: UUID
    public var name: String
    public var gateway: String
    public var service: Service
    public var disableUDP: Bool
    public var rememberLogin: Bool?
    public var keepAlive: Bool?

    public init(
        id: UUID = UUID(), name: String = "", gateway: String = "", service: Service = .anyconnect,
        disableUDP: Bool = false, rememberLogin: Bool = false, keepAlive: Bool = false
    ) {
        self.id = id
        self.revision = UUID()
        self.name = name
        self.gateway = gateway
        self.service = service
        self.disableUDP = disableUDP
        self.rememberLogin = rememberLogin
        self.keepAlive = keepAlive
    }
    public var isValid: Bool {
        (1...80).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
            && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            && VPNCredentialScope(gateway: gateway, vpnProtocol: service.rawValue, realm: "").isValid
    }
    package var version: VPNConnectionVersion { VPNConnectionVersion(id: id, revision: revision) }
    package var helperConfiguration: VPNHelperConfiguration {
        VPNHelperConfiguration(
            gateway: gateway, protocol: service.rawValue, disableUDP: disableUDP, keepAlive: keepAlive == true)
    }
    package func sameTransport(as other: VPNConnection) -> Bool {
        id == other.id && gateway == other.gateway && service == other.service && disableUDP == other.disableUDP
            && (keepAlive == true) == (other.keepAlive == true)
    }
}

package struct VPNConfiguration: Codable, Equatable, Sendable {
    package var version = 1
    package var connections: [VPNConnection] = []
    package var spaces: [UUID: SpaceVPNSettings] = [:]

    package init(version: Int = 1, connections: [VPNConnection] = [], spaces: [UUID: SpaceVPNSettings] = [:]) {
        self.version = version
        self.connections = connections
        self.spaces = spaces
    }

    package mutating func saveConnection(_ value: VPNConnection) throws {
        guard value.isValid else { throw VPNConfigurationError.invalid }
        if let index = connections.firstIndex(where: { $0.id == value.id }) {
            var updated = value
            updated.revision = value.sameTransport(as: connections[index]) ? connections[index].revision : UUID()
            connections[index] = updated
        } else {
            connections.append(value)
        }
    }

    package mutating func removeConnection(_ id: UUID) {
        connections.removeAll { $0.id == id }
    }

    private static let limit = 1_048_576

    package static func read(from url: URL) throws -> Self {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
            ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= limit
        else { throw VPNConfigurationError.invalid }
        let file = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try file.validate()
        return file
    }

    package func write(to url: URL?) throws {
        try validate()
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.limit else { throw VPNConfigurationError.invalid }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        #if !os(Windows)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    package func validate() throws {
        guard version == 1, connections.allSatisfy(\.isValid), Set(connections.map(\.id)).count == connections.count
        else {
            throw VPNConfigurationError.invalid
        }
        // A removed connection intentionally leaves its enabled Space blocked.
    }
}

package enum VPNConfigurationError: LocalizedError {
    case invalid, unavailable
    package var errorDescription: String? {
        switch self {
        case .invalid: "The VPN settings are invalid. Check the connection name and HTTPS gateway."
        case .unavailable: "VPN settings could not be read. Browsing stays blocked until they are restored."
        }
    }
}
