import AvenCore
import Foundation
import XCTest
@testable import AvenKit

@MainActor
final class VPNConfigurationTests: XCTestCase {
    func testSavingIsOptInAndOlderConnectionsKeepTheirKeychainConsent() throws {
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        XCTAssertEqual(connection.rememberLogin, false)
        var encoded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(connection)) as? [String: Any])
        encoded.removeValue(forKey: "rememberLogin")
        let legacy = try JSONDecoder().decode(VPNConnection.self, from: JSONSerialization.data(withJSONObject: encoded))
        XCTAssertNil(legacy.rememberLogin)
    }
    func testKeepAliveIsOptInAndChangesOnlyTheTransportRevision() throws {
        var connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        XCTAssertFalse(connection.helperConfiguration.keepAlive)
        var encoded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(connection)) as? [String: Any])
        encoded.removeValue(forKey: "keepAlive")
        let legacy = try JSONDecoder().decode(VPNConnection.self, from: JSONSerialization.data(withJSONObject: encoded))
        XCTAssertNil(legacy.keepAlive)
        XCTAssertTrue(connection.sameTransport(as: legacy))
        connection.keepAlive = true
        XCTAssertTrue(connection.helperConfiguration.keepAlive)
        XCTAssertFalse(connection.sameTransport(as: legacy))
        XCTAssertEqual(try JSONDecoder().decode(VPNConnection.self, from: JSONEncoder().encode(connection)), connection)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.spaceVPN.saveConnection(legacy)
        XCTAssertNil(store.spaceVPN.error)
        let previous = try XCTUnwrap(store.spaceVPN.connections.first)
        store.spaceVPN.saveConnection(connection)
        XCTAssertNil(store.spaceVPN.error)
        let updated = try XCTUnwrap(store.spaceVPN.connections.first)
        XCTAssertNotEqual(previous.revision, updated.revision)
        XCTAssertEqual(updated.id, previous.id)
        XCTAssertEqual(updated.rememberLogin, previous.rememberLogin)
        XCTAssertEqual(updated.keepAlive, true)
    }

    func testLocalConfigurationRoundTripDoesNotContainLoginFields() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("vpn.json")
        let file = VPNConfigurationFile(url: url)
        let connection = VPNConnection(name: "Work", gateway: "https://vpn.invalid")
        let space = UUID()
        var next = VPNConfiguration()
        next.connections = [connection]
        next.spaces[space] = SpaceVPNSettings(enabled: true, connectionID: connection.id)
        try file.save(next)
        XCTAssertEqual(VPNConfigurationFile(url: url).configuration, next)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("username"))
        XCTAssertFalse(text.contains("password"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }
    func testMalformedFileIsPreservedAndCannotSilentlyDisableProtection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data("incomplete settings".utf8)
        try data.write(to: url)
        let file = VPNConfigurationFile(url: url)
        XCTAssertNotNil(file.failure)
        XCTAssertThrowsError(try file.save(VPNConfiguration()))
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
    func testRemovingAConnectionRetainsTheEnabledSpaceAndBlocksItsRoute() throws {
        let space = UUID(), connection = UUID()
        var config = VPNConfiguration()
        config.spaces[space] = SpaceVPNSettings(
            enabled: true, connectionID: connection, disconnectedTraffic: .allowDirect)
        try config.validate()
        let policy = SpaceNetworkPolicy(spaceID: space, settings: try XCTUnwrap(config.spaces[space]))
        XCTAssertEqual(policy.route(connections: [:]), .blocked(.missingConnection))
    }
    func testNativeFeatureRequestsHaveNoHostNetworkFallback() async {
        let store = AvenStore(
            engine: nil, stateURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { store.shutdown() }
        do {
            _ = try await store.fetchNetwork(
                URLRequest(url: URL(string: "https://example.invalid")!), profile: store.space.profileID)
            XCTFail("A missing routed engine must not create a URLSession request")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
    }
}
