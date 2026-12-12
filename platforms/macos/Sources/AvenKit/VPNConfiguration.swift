import AvenCore
import Combine
import Foundation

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
    var version: VPNConnectionVersion { VPNConnectionVersion(id: id, revision: revision) }
    var helperConfiguration: VPNHelperConfiguration {
        VPNHelperConfiguration(
            gateway: gateway, protocol: service.rawValue, disableUDP: disableUDP, keepAlive: keepAlive == true)
    }
    func sameTransport(as other: VPNConnection) -> Bool {
        id == other.id && gateway == other.gateway && service == other.service && disableUDP == other.disableUDP
            && (keepAlive == true) == (other.keepAlive == true)
    }
}

struct VPNConfiguration: Codable, Equatable {
    var version = 1
    var connections: [VPNConnection] = []
    var spaces: [UUID: SpaceVPNSettings] = [:]

    func validate() throws {
        guard version == 1, connections.allSatisfy(\.isValid), Set(connections.map(\.id)).count == connections.count
        else {
            throw VPNConfigurationError.invalid
        }
        // A removed connection intentionally leaves its enabled Space blocked.
    }
}

enum VPNConfigurationError: LocalizedError {
    case invalid, unavailable
    var errorDescription: String? {
        switch self {
        case .invalid: "The VPN settings are invalid. Check the connection name and HTTPS gateway."
        case .unavailable: "VPN settings could not be read. Browsing stays blocked until they are restored."
        }
    }
}

@MainActor
final class VPNConfigurationFile: ObservableObject {
    @Published private(set) var configuration: VPNConfiguration
    @Published private(set) var failure: String?
    private let url: URL?

    init(url: URL?, initial: VPNConfiguration = VPNConfiguration()) {
        self.url = url
        configuration = initial
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 1_048_576 else {
                throw VPNConfigurationError.invalid
            }
            let loaded = try JSONDecoder().decode(VPNConfiguration.self, from: Data(contentsOf: url))
            try loaded.validate()
            configuration = loaded
        } catch {
            failure = VPNConfigurationError.unavailable.localizedDescription
        }
    }

    func save(_ next: VPNConfiguration) throws {
        guard failure == nil else { throw VPNConfigurationError.unavailable }
        try next.validate()
        if let url {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(next)
            guard data.count <= 1_048_576 else { throw VPNConfigurationError.invalid }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        configuration = next
        failure = nil
    }
}
