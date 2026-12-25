import Foundation

public struct SpaceVPNSettings: Codable, Equatable, Sendable {
    public enum DisconnectedTraffic: String, Codable, Sendable {
        case block, allowDirect
    }

    public var enabled: Bool
    public var connectionID: UUID?
    public var disconnectedTraffic: DisconnectedTraffic

    public init(
        enabled: Bool = false, connectionID: UUID? = nil, disconnectedTraffic: DisconnectedTraffic = .block
    ) {
        self.enabled = enabled
        self.connectionID = connectionID
        self.disconnectedTraffic = disconnectedTraffic
    }
}

package enum BrowserNetworkOwner: Hashable, Sendable {
    case space(UUID)
    case profileBackground(UUID)
}

package struct VPNConnectionVersion: Equatable, Hashable, Sendable {
    package let id: UUID
    package let revision: UUID

    package init(id: UUID, revision: UUID) {
        self.id = id
        self.revision = revision
    }
}

package struct VPNTransportIdentity: Equatable, Hashable, Sendable {
    package let spaceID: UUID
    package let connection: VPNConnectionVersion
    package let generation: UInt64

    package init(spaceID: UUID, connection: VPNConnectionVersion, generation: UInt64) {
        self.spaceID = spaceID
        self.connection = connection
        self.generation = generation
    }
}

package enum NetworkBlockReason: Equatable, Sendable {
    case missingConnection, disconnected, conflictingVPNs, inaccessibleProfile, invalidTransport
}

package enum BrowserNetworkRoute: Equatable, Sendable {
    case direct
    case tunnel(VPNTransportIdentity)
    case blocked(NetworkBlockReason)
}

package struct SpaceNetworkPolicy: Equatable, Sendable {
    package let spaceID: UUID
    package let settings: SpaceVPNSettings
    package let transport: VPNTransportIdentity?

    package init(spaceID: UUID, settings: SpaceVPNSettings, transport: VPNTransportIdentity? = nil) {
        self.spaceID = spaceID
        self.settings = settings
        self.transport = transport
    }

    package func route(connections: [UUID: VPNConnectionVersion]) -> BrowserNetworkRoute {
        guard settings.enabled else { return .direct }
        guard let id = settings.connectionID, let connection = connections[id], connection.id == id else {
            return .blocked(.missingConnection)
        }
        if let transport, transport.connection == connection {
            guard transport.spaceID == spaceID, transport.generation != 0 else { return .blocked(.invalidTransport) }
            return .tunnel(transport)
        }
        return settings.disconnectedTraffic == .allowDirect ? .direct : .blocked(.disconnected)
    }

    package enum DirectRouteRestriction: Equatable, Sendable {
        case configuration
        case changing(UUID)
        case tunnel(UUID)
        case blocked(NetworkBlockReason, UUID?)
    }

    // A direct-only engine shares a website data store across a profile. Both the page
    // and its background traffic must be able to use the ordinary network route.
    package static func directRouteRestriction(
        space: UUID?, policies: [SpaceNetworkPolicy], connections: [UUID: VPNConnectionVersion],
        changing: Set<UUID>
    ) -> DirectRouteRestriction? {
        guard !policies.isEmpty, space == nil || policies.contains(where: { $0.spaceID == space }) else {
            return .blocked(.inaccessibleProfile, nil)
        }
        if let pending = policies.first(where: { changing.contains($0.spaceID) }) {
            return .changing(pending.spaceID)
        }
        switch backgroundRoute(policies: policies, connections: connections, accessible: true) {
        case .direct:
            return nil
        case .tunnel(let carrier):
            return .tunnel(carrier.spaceID)
        case .blocked(let reason):
            let source = policies.first { $0.route(connections: connections) == .blocked(reason) }
            return .blocked(reason, source?.spaceID)
        }
    }

    // Shared background execution stays profile-owned. A regular Space without
    // VPN imposes no VPN requirement on that shared execution.
    package static func backgroundRoute(
        policies: [SpaceNetworkPolicy], connections: [UUID: VPNConnectionVersion], accessible: Bool,
        current: VPNTransportIdentity? = nil
    ) -> BrowserNetworkRoute {
        guard accessible else { return .blocked(.inaccessibleProfile) }
        let enabled = policies.filter(\.settings.enabled)
        guard !enabled.isEmpty else { return .direct }
        var required = Set<VPNConnectionVersion>()
        for policy in enabled {
            guard let id = policy.settings.connectionID, let connection = connections[id], connection.id == id else {
                return .blocked(.missingConnection)
            }
            required.insert(connection)
        }
        guard required.count == 1 else { return .blocked(.conflictingVPNs) }
        var carriers = [VPNTransportIdentity]()
        for policy in enabled {
            switch policy.route(connections: connections) {
            case .tunnel(let transport): carriers.append(transport)
            case .blocked(.invalidTransport): return .blocked(.invalidTransport)
            default: break
            }
        }
        if let current, carriers.contains(current) { return .tunnel(current) }
        if let carrier = carriers.min(by: { $0.spaceID.uuidString < $1.spaceID.uuidString }) {
            return .tunnel(carrier)
        }
        return enabled.allSatisfy { $0.settings.disconnectedTraffic == .allowDirect }
            ? .direct : .blocked(.disconnected)
    }
}

extension Workspace {
    // Domain bindings apply in regular Spaces even before a mapped page opens.
    // Protected profiles remain exclusive to their protected Space.
    package func backgroundNetworkSpaces(for profile: UUID, isPrivate: Bool) -> Set<UUID> {
        guard profiles.contains(where: { $0.id == profile }) else { return [] }
        if let protected = protectedSpace(forProfile: profile) { return [protected.id] }
        let mapped =
            !isPrivate
            && websiteProfiles?.contains { host, target in
                guard target == profile, let normalized = WebsiteProfile.host(from: host), normalized == host else {
                    return false
                }
                return WebsiteProfile.allowsAssignment(for: normalized)
            } == true
        return Set(
            spaces.compactMap { space in
                guard space.protection == nil else { return nil }
                if space.profileID == profile || mapped { return space.id }
                return space.tabs.contains { createdPage(for: $0.id, isPrivate: isPrivate)?.profile == profile }
                    ? space.id : nil
            })
    }
}
