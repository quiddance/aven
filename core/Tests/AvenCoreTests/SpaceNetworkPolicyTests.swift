import XCTest

@testable import AvenCore

final class SpaceNetworkPolicyTests: XCTestCase {
    private let first = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let second = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    private let vpn = VPNConnectionVersion(id: UUID(), revision: UUID())

    private func policy(
        _ space: UUID, connection: VPNConnectionVersion? = nil, connected: Bool = true,
        fallback: SpaceVPNSettings.DisconnectedTraffic = .block
    ) -> SpaceNetworkPolicy {
        let connection = connection ?? vpn
        return SpaceNetworkPolicy(
            spaceID: space,
            settings: SpaceVPNSettings(enabled: true, connectionID: connection.id, disconnectedTraffic: fallback),
            transport: connected ? VPNTransportIdentity(spaceID: space, connection: connection, generation: 17) : nil)
    }

    func testDirectPlaybackChecksProfileRouteAndIdentifiesTheBlockingSpace() {
        let direct = SpaceNetworkPolicy(spaceID: first, settings: SpaceVPNSettings())
        let fallback = policy(second, connected: false, fallback: .allowDirect)
        func restriction(_ policies: [SpaceNetworkPolicy], changing: Set<UUID> = [])
            -> SpaceNetworkPolicy.DirectRouteRestriction?
        {
            SpaceNetworkPolicy.directRouteRestriction(
                space: first, policies: policies, connections: [vpn.id: vpn], changing: changing)
        }
        XCTAssertNil(restriction([direct]))
        XCTAssertNil(restriction([direct, fallback]))
        XCTAssertEqual(restriction([fallback]), .blocked(.inaccessibleProfile, nil))
        XCTAssertEqual(restriction([direct, fallback], changing: [second]), .changing(second))
        XCTAssertEqual(restriction([direct, policy(second)]), .tunnel(second))
        XCTAssertEqual(restriction([direct, policy(second, connected: false)]), .blocked(.disconnected, second))
        let missing = SpaceNetworkPolicy(spaceID: second, settings: SpaceVPNSettings(enabled: true))
        XCTAssertEqual(restriction([direct, missing]), .blocked(.missingConnection, second))
        let other = VPNConnectionVersion(id: UUID(), revision: UUID())
        XCTAssertEqual(
            SpaceNetworkPolicy.directRouteRestriction(
                space: nil,
                policies: [fallback, policy(first, connection: other, connected: false, fallback: .allowDirect)],
                connections: [vpn.id: vpn, other.id: other], changing: []),
            .blocked(.conflictingVPNs, nil))
    }

    func testSharedBackgroundUsesTheRequiredVPNWithoutSplittingProfileData() throws {
        let enabled = policy(first)
        let direct = SpaceNetworkPolicy(spaceID: second, settings: SpaceVPNSettings())
        let connections = [vpn.id: vpn]
        XCTAssertEqual(direct.route(connections: connections), .direct)
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: [direct, enabled], connections: connections, accessible: true),
            enabled.route(connections: connections))
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: [enabled, direct], connections: connections, accessible: true),
            enabled.route(connections: connections))
        let decoded = try JSONDecoder().decode(SpaceVPNSettings.self, from: JSONEncoder().encode(enabled.settings))
        XCTAssertEqual(decoded, enabled.settings)
    }

    func testConflictingOrMissingConnectionsNeverChooseOneSpacesVPNOrDirectFallback() {
        let other = VPNConnectionVersion(id: UUID(), revision: UUID())
        let policies = [
            policy(first, fallback: .allowDirect), policy(second, connection: other, fallback: .allowDirect),
        ]
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: policies, connections: [vpn.id: vpn, other.id: other], accessible: true),
            .blocked(.conflictingVPNs))
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(policies: policies, connections: [vpn.id: vpn], accessible: true),
            .blocked(.missingConnection))
        let missing = SpaceNetworkPolicy(
            spaceID: first, settings: SpaceVPNSettings(enabled: true, disconnectedTraffic: .allowDirect))
        XCTAssertEqual(missing.route(connections: [vpn.id: vpn]), .blocked(.missingConnection))
    }

    func testFallbackRequiresEveryApplicableSpaceToPermitDirectTraffic() {
        let permissive = policy(first, connected: false, fallback: .allowDirect)
        let strict = policy(second, connected: false)
        let connections = [vpn.id: vpn]
        XCTAssertEqual(permissive.route(connections: connections), .direct)
        XCTAssertEqual(strict.route(connections: connections), .blocked(.disconnected))
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: [permissive, strict], connections: connections, accessible: true),
            .blocked(.disconnected))
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(policies: [permissive], connections: connections, accessible: true),
            .direct)
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(policies: [], connections: connections, accessible: false),
            .blocked(.inaccessibleProfile))
    }

    func testSharedBackgroundKeepsItsCarrierWhileAnotherSpaceConnectsOrSelectionChanges() throws {
        let a = policy(first)
        let b = policy(second)
        let current = try XCTUnwrap(b.transport)
        let connections = [vpn.id: vpn]
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: [a, b], connections: connections, accessible: true, current: current),
            .tunnel(current))
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: [b, a], connections: connections, accessible: true, current: current),
            .tunnel(current))
        XCTAssertEqual(
            SpaceNetworkPolicy.backgroundRoute(
                policies: [a], connections: connections, accessible: true, current: current),
            a.route(connections: connections))
    }

    func testEditedConfigurationAndMalformedTransportCannotReuseTheOldTunnel() {
        let original = policy(first)
        let changed = VPNConnectionVersion(id: vpn.id, revision: UUID())
        XCTAssertEqual(original.route(connections: [changed.id: changed]), .blocked(.disconnected))
        let invalid = SpaceNetworkPolicy(
            spaceID: first, settings: original.settings,
            transport: VPNTransportIdentity(spaceID: second, connection: vpn, generation: 17))
        XCTAssertEqual(invalid.route(connections: [vpn.id: vpn]), .blocked(.invalidTransport))
        let zero = SpaceNetworkPolicy(
            spaceID: first, settings: original.settings,
            transport: VPNTransportIdentity(spaceID: first, connection: vpn, generation: 0))
        XCTAssertEqual(zero.route(connections: [vpn.id: vpn]), .blocked(.invalidTransport))
    }

    func testBackgroundOwnershipIncludesMappedProfilesAndPreservesPrivateProfileExclusivity() throws {
        var workspace = Workspace()
        let profile = AvenProfile(name: "Mapped")
        workspace.profiles.append(profile)
        workspace.spaces.append(AvenSpace(name: "Work", profileID: workspace.profiles[0].id))
        workspace.websiteProfiles = ["service.invalid": profile.id]
        let originalProfiles = workspace.profiles
        XCTAssertEqual(
            workspace.backgroundNetworkSpaces(for: profile.id, isPrivate: false), Set(workspace.spaces.map(\.id)))
        XCTAssertTrue(workspace.backgroundNetworkSpaces(for: profile.id, isPrivate: true).isEmpty)
        let protectedProfile = AvenProfile(name: "Protected")
        workspace.profiles.append(protectedProfile)
        var protected = AvenSpace(name: "Private", profileID: protectedProfile.id)
        protected.protection = SpaceProtectionSettings(method: .password)
        workspace.spaces.append(protected)
        XCTAssertEqual(workspace.backgroundNetworkSpaces(for: protectedProfile.id, isPrivate: false), [protected.id])
        XCTAssertFalse(workspace.backgroundNetworkSpaces(for: profile.id, isPrivate: false).contains(protected.id))
        XCTAssertEqual(Array(workspace.profiles.prefix(originalProfiles.count)), originalProfiles)
        XCTAssertTrue(workspace.backgroundNetworkSpaces(for: UUID(), isPrivate: false).isEmpty)
    }

    func testRouteChangesStayUnavailableUntilRetirementAndRejectStaleCompletions() throws {
        let owner = BrowserNetworkOwner.space(first)
        let other = BrowserNetworkOwner.space(second)
        var transitions = NetworkRouteTransitions()
        let direct = try XCTUnwrap(transitions.begin(owner: owner, destination: .direct))
        let old = try XCTUnwrap(transitions.commit(direct))
        let unrelated = try XCTUnwrap(transitions.begin(owner: other, destination: .direct))
        let otherLease = try XCTUnwrap(transitions.commit(unrelated))
        let vpnChange = try XCTUnwrap(
            transitions.begin(owner: owner, destination: policy(first).route(connections: [vpn.id: vpn])))
        XCTAssertEqual(vpnChange.retiring, old)
        XCTAssertNil(transitions.lease(for: owner))
        XCTAssertNil(transitions.begin(owner: owner, destination: policy(first).route(connections: [vpn.id: vpn])))
        XCTAssertEqual(transitions.lease(for: other), otherLease)
        let changedAgain = try XCTUnwrap(transitions.begin(owner: owner, destination: .blocked(.disconnected)))
        XCTAssertEqual(changedAgain.retiring, old)
        XCTAssertNil(transitions.commit(vpnChange))
        XCTAssertNil(transitions.lease(for: owner))
        let blocked = try XCTUnwrap(transitions.commit(changedAgain))
        XCTAssertEqual(blocked.route, .blocked(.disconnected))
        XCTAssertNotEqual(blocked.id, old.id)
        XCTAssertNil(transitions.commit(changedAgain))
        XCTAssertEqual(transitions.remove(owner), blocked)
        XCTAssertNil(transitions.lease(for: owner))
    }
}
