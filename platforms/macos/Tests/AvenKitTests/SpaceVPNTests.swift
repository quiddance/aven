import AppKit
import AvenBridge
import AvenCore
import XCTest
@testable import AvenKit

@MainActor
private final class RoutedEngine: TestEngine {
    var spaceNetworkCapabilities: UInt { 511 }
    var snapshots: [[String: Any]] = []
    var pendingRoutes: [@Sendable (Bool, String?) -> Void] = []
    var deferRoutes = false
    func createPage(
        _ identifier: String, profile: String, space: String,
        completion: @escaping @Sendable (AVPage?, String?) -> Void
    ) {
        createPage(identifier, profile: profile, completion: completion)
    }
    func configureNetworks(_ snapshot: [String: Any], completion: @escaping @Sendable (Bool, String?) -> Void) {
        snapshots.append(snapshot)
        if deferRoutes { pendingRoutes.append(completion) } else { completion(true, nil) }
    }
}

private actor MemoryVPNCredentials: VPNCredentialStorage {
    var records: [UUID: VPNStoredLogin] = [:]
    var writes = 0
    var reads = 0
    func read(_ connectionID: UUID) -> VPNStoredLogin? {
        reads += 1
        return records[connectionID]
    }
    func save(_ login: VPNLogin, connectionID: UUID, scope: VPNCredentialScope) {
        records[connectionID] = VPNStoredLogin(scope: scope, login: login)
        writes += 1
    }
    func remove(_ connectionID: UUID) { records[connectionID] = nil }
}

@MainActor
final class SpaceVPNTests: XCTestCase {
    private func store(
        _ engine: RoutedEngine, mode: String = "coordinator", credentials: (any VPNCredentialStorage)? = nil,
        stateURL: URL? = nil
    ) -> AvenStore {
        let url =
            stateURL
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("workspace.json")
        let store = AvenStore(engine: engine, stateURL: url)
        if let credentials { store.spaceVPN.credentials = credentials }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("vpn_helper_fixture.py")
        store.spaceVPN.helperFactory = { connection, space, generation in
            try await VPNHelperProcess(
                executable: URL(fileURLWithPath: "/usr/bin/python3"),
                arguments: [fixture.path, mode], space: space, generation: generation,
                configuration: connection.helperConfiguration)
        }
        return store
    }
    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The routed fixture did not reach its expected state")
    }
    private func modes(_ engine: RoutedEngine) -> Set<String> {
        let profiles = engine.snapshots.last?["profiles"] as? [String: [[String: Any]]] ?? [:]
        return Set(profiles.values.flatMap { $0 }.compactMap { $0["mode"] as? String })
    }
    func testRestoredVPNWaitsForConnectAndKeepsItsTrafficPolicyAcrossRelaunch() async throws {
        for policy: SpaceVPNSettings.DisconnectedTraffic in [.block, .allowDirect] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let stateURL = directory.appendingPathComponent("workspace.json")
            let workspace = Workspace()
            try workspace.save(to: stateURL)
            let space = workspace.selectedSpaceID
            let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: true)
            let settings = SpaceVPNSettings(enabled: true, connectionID: connection.id, disconnectedTraffic: policy)
            var config = VPNConfiguration()
            config.connections = [connection]
            config.spaces[space] = settings
            let configURL = directory.appendingPathComponent("vpn.json")
            try VPNConfigurationFile(url: configURL).save(config)
            let saved = try Data(contentsOf: configURL)
            let credentials = MemoryVPNCredentials()
            await credentials.save(
                VPNLogin(username: "fixture-user", password: "dummy-password"), connectionID: connection.id,
                scope: VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "{}"))
            for launch in 0..<2 {
                let engine = RoutedEngine()
                let actual = store(
                    engine, mode: "coordinator-login-mixed", credentials: credentials, stateURL: stateURL)
                defer { actual.shutdown() }
                let vpn = actual.spaceVPN
                let helperFactory = vpn.helperFactory
                var attempts = 0
                vpn.helperFactory = { connection, space, generation in
                    attempts += 1
                    return try await helperFactory(connection, space, generation)
                }
                let readsBefore = await credentials.reads
                vpn.reconcile()
                actual.workspace.spaces[0].name = "Restored Space"
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
                for _ in 0..<10 { await Task.yield() }
                XCTAssertEqual(attempts, 0, "Restoring and reconciling launch \(launch) must not start a helper")
                let readsAfter = await credentials.reads
                XCTAssertEqual(readsAfter, readsBefore)
                XCTAssertNil(vpn.authentication)
                XCTAssertNil(vpn.error)
                XCTAssertEqual(vpn.settings(for: space), settings)
                XCTAssertEqual(vpn.connections, [connection])
                XCTAssertEqual(try Data(contentsOf: configURL), saved)
                XCTAssertEqual(
                    vpn.status(for: space),
                    policy == .block ? .blocked("VPN disconnected · Traffic blocked") : .directFallback)
                XCTAssertEqual(modes(engine), policy == .block ? ["blocked"] : ["direct"])

                vpn.connect(space)
                try await eventually { vpn.authentication != nil }
                XCTAssertEqual(attempts, 1)
                let form = try XCTUnwrap(vpn.authentication)
                XCTAssertEqual(form.fields.map(\.name), ["otp"])
                vpn.answerAuthentication(form.id, values: ["otp": "123456"])
                try await eventually { vpn.status(for: space) == .connected }
                XCTAssertEqual(try Data(contentsOf: configURL), saved)
                actual.shutdown()
            }
        }
    }

    func testWakeStillReconnectsAConnectionStartedInThisBrowserSession() async throws {
        let actual = store(RoutedEngine())
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let vpn = actual.spaceVPN, space = actual.space.id
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: space)
        try await eventually { vpn.status(for: space) == .connected }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        try await eventually { vpn.status(for: space) == .blocked("VPN disconnected · Traffic blocked") }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await eventually { vpn.status(for: space) == .connected }
        vpn.disconnect(space)
        try await eventually { vpn.status(for: space) == .blocked("VPN disconnected · Traffic blocked") }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(vpn.status(for: space), .blocked("VPN disconnected · Traffic blocked"))
    }

    func testCreationInstallsVPNBeforePublishingAnyRouteAndPreservesIcon() throws {
        let engine = RoutedEngine(), actual = store(engine)
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        actual.spaceVPN.saveConnection(connection)
        engine.snapshots.removeAll()
        XCTAssertTrue(
            actual.createSpace(
                name: " Work ", symbol: "briefcase.fill", profileID: actual.space.profileID,
                vpn: .init(enabled: true, connectionID: connection.id)))
        let space = actual.space
        XCTAssertEqual(space.name, "Work")
        XCTAssertEqual(space.symbol, "briefcase.fill")
        XCTAssertTrue(actual.spaceVPN.settings(for: space.id).enabled)
        let routes = engine.snapshots.flatMap { snapshot in
            (snapshot["profiles"] as? [String: [[String: Any]]] ?? [:]).values.flatMap { $0 }
        }.filter { $0["space"] as? String == space.id.uuidString }
        XCTAssertFalse(routes.isEmpty)
        XCTAssertTrue(routes.allSatisfy { $0["mode"] as? String == "blocked" })
    }

    func testCreationRefusesMissingVPNWithoutLeakingANewSpaceOrProfile() {
        let engine = RoutedEngine(), actual = store(engine)
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let before = actual.workspace
        XCTAssertFalse(
            actual.createSpace(
                name: "Work", symbol: "house.fill", profileID: nil,
                vpn: .init(enabled: true, connectionID: UUID())))
        XCTAssertEqual(actual.workspace, before)
        XCTAssertTrue(actual.createSpace(name: "Personal", symbol: "🏡", profileID: nil, vpn: .init()))
        XCTAssertEqual(actual.workspace.profiles.count, before.profiles.count + 1)
        XCTAssertEqual(actual.space.symbol, "🏡")
        XCTAssertFalse(actual.spaceVPN.settings(for: actual.space.id).enabled)
    }

    func testNewProfileAndSpaceCommitTogetherWithIndependentNamesAndIcons() throws {
        let engine = RoutedEngine(), actual = store(engine)
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let before = actual.workspace
        XCTAssertFalse(
            actual.createSpace(
                name: "Work", symbol: "briefcase.fill", profileID: nil,
                newProfile: AvenProfile(name: "   ", icon: "house.fill"), vpn: .init()))
        XCTAssertEqual(actual.workspace, before)
        XCTAssertTrue(
            actual.createSpace(
                name: "Client work", symbol: "briefcase.fill", profileID: nil,
                newProfile: AvenProfile(name: " Company ", icon: "house.fill"), vpn: .init()))
        XCTAssertEqual(actual.workspace.profiles.count, before.profiles.count + 1)
        let profile = try XCTUnwrap(actual.workspace.profiles.first { $0.id == actual.space.profileID })
        XCTAssertEqual(profile.name, "Company")
        XCTAssertEqual(profile.icon, "house.fill")
        XCTAssertEqual(actual.space.name, "Client work")
        XCTAssertEqual(actual.space.symbol, "briefcase.fill")
    }

    func testVPNDisabledPageWaitsForItsDirectRouteEvenWhenSharedBackgroundIsBlocked() throws {
        let engine = RoutedEngine(), actual = store(engine)
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let direct = actual.space
        let work = AvenSpace(name: "Work", profileID: direct.profileID)
        actual.workspace.spaces.append(work)
        actual.spaceVPN.setSettings(.init(enabled: true), for: work.id)
        engine.deferRoutes = true
        var delivered = false
        actual.createNetworkPage(UUID().uuidString, profile: direct.profileID, space: direct.id) { page, error in
            delivered = true
            XCTAssertNotNil(page)
            XCTAssertNil(error)
        }
        XCTAssertFalse(delivered)
        let rows = try XCTUnwrap(
            (engine.snapshots.last?["profiles"] as? [String: [[String: Any]]])?[direct.profileID.uuidString])
        XCTAssertEqual(rows.first { $0["space"] as? String == direct.id.uuidString }?["mode"] as? String, "direct")
        XCTAssertEqual(rows.first { $0["space"] == nil }?["mode"] as? String, "blocked")
        let replies = engine.pendingRoutes
        engine.pendingRoutes.removeAll()
        XCTAssertEqual(replies.count, 1)
        for reply in replies { reply(true, nil) }
        XCTAssertTrue(delivered)
    }

    func testUnacknowledgedPageIsClosedWhenRouteInstallationFails() {
        let engine = RoutedEngine(), actual = store(engine)
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        engine.deferRoutes = true
        let id = UUID().uuidString
        var delivered = false
        actual.createNetworkPage(id, profile: actual.space.profileID, space: actual.space.id) { page, error in
            delivered = true
            XCTAssertNil(page)
            XCTAssertNotNil(error)
        }
        XCTAssertFalse(delivered)
        let replies = engine.pendingRoutes
        engine.pendingRoutes.removeAll()
        for reply in replies { reply(false, "Route fixture refusal") }
        XCTAssertTrue(delivered)
        XCTAssertTrue(engine.closed.contains(id))
    }

    func testConcurrentPagesWaitForTheNewestRouteAcknowledgment() {
        let engine = RoutedEngine(), actual = store(engine)
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        engine.deferRoutes = true
        var delivered = 0
        for _ in 0..<2 {
            actual.createNetworkPage(UUID().uuidString, profile: actual.space.profileID, space: actual.space.id) {
                page, error in
                XCTAssertNotNil(page)
                XCTAssertNil(error)
                delivered += 1
            }
        }
        XCTAssertEqual(delivered, 0)
        let replies = engine.pendingRoutes
        engine.pendingRoutes.removeAll()
        XCTAssertEqual(replies.count, 2)
        replies.first?(false, "Superseded route snapshot")
        XCTAssertEqual(delivered, 0)
        replies.last?(true, nil)
        XCTAssertEqual(delivered, 2)
        XCTAssertNil(actual.spaceVPN.error)
    }

    func testPendingPageCannotEscapeAProfileLockOrShutdown() {
        for shutdown in [false, true] {
            let engine = RoutedEngine(), actual = store(engine)
            defer {
                actual.shutdown()
                try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
            }
            engine.deferRoutes = true
            let id = UUID().uuidString
            var delivered = 0
            actual.createNetworkPage(id, profile: actual.space.profileID, space: actual.space.id) { page, error in
                XCTAssertNil(page)
                XCTAssertNotNil(error)
                delivered += 1
            }
            if shutdown {
                actual.shutdown()
            } else {
                actual.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
            }
            let replies = engine.pendingRoutes
            engine.pendingRoutes.removeAll()
            for reply in replies { reply(true, nil) }
            XCTAssertEqual(delivered, 1)
            XCTAssertTrue(engine.closed.contains(id))
        }
    }
    func testReadyHelperDoesNotMeanConnectedUntilNativeAcknowledgesRoutes() async throws {
        let engine = RoutedEngine()
        let actual = self.store(engine), vpn = actual.spaceVPN, space = actual.space.id
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        vpn.saveConnection(connection)
        engine.deferRoutes = true
        vpn.setSettings(SpaceVPNSettings(enabled: true, connectionID: connection.id), for: space)
        try await eventually { modes(engine).contains("vpn") }
        XCTAssertNotEqual(vpn.status(for: space), .connected)
        let replies = engine.pendingRoutes
        engine.pendingRoutes.removeAll()
        for reply in replies { reply(true, nil) }
        XCTAssertEqual(vpn.status(for: space), .connected)
        XCTAssertTrue(
            actual.responds(
                to: #selector(AVEngineEvents.openNetworkFlow(space:generation:operation:endpoint:completion:))))
        XCTAssertTrue(
            actual.responds(to: #selector(AVEngineEvents.resolveNetworkHost(space:generation:host:completion:))))
        XCTAssertTrue(
            actual.responds(
                to: #selector(AVEngineEvents.resolveNetworkHost(space:generation:host:includingAliases:completion:))))
        let (addresses, aliases) = await vpn.resolve(
            space: space, generation: 1, host: "internal.invalid", includingAliases: true)
        XCTAssertEqual(aliases, ["internal.invalid", "alias.example"])
        XCTAssertEqual(addresses, ["10.11.12.14", "fd00::14"])
        engine.deferRoutes = false
        vpn.disconnect(space)
        XCTAssertEqual(modes(engine), ["blocked"])
        try await eventually { vpn.status(for: space) != .disconnecting }
        let retired = await vpn.openFlow(space: space, generation: 1, operation: "tcp", endpoint: "192.0.2.1:443")
        XCTAssertNil(retired)
    }
    func testExplicitFallbackIsPublishedOnlyAfterRetiringTheHelper() async throws {
        let engine = RoutedEngine()
        let actual = self.store(engine), vpn = actual.spaceVPN, space = actual.space.id
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        vpn.saveConnection(connection)
        vpn.setSettings(
            SpaceVPNSettings(enabled: true, connectionID: connection.id, disconnectedTraffic: .allowDirect), for: space)
        try await eventually { vpn.status(for: space) == .connected }
        vpn.disconnect(space)
        XCTAssertEqual(modes(engine), ["blocked"])
        try await eventually { vpn.status(for: space) == .directFallback }
        XCTAssertEqual(modes(engine), ["direct"])
    }

    func testStoredLoginConnectsWithoutPresentingCredentialsAndLegacyConsentIsPreserved() async throws {
        let credentials = MemoryVPNCredentials()
        let actual = store(RoutedEngine(), mode: "coordinator-login", credentials: credentials), vpn = actual.spaceVPN
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        var connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        connection.rememberLogin = nil
        await credentials.save(
            VPNLogin(username: "fixture-user", password: "dummy-password"), connectionID: connection.id,
            scope: VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "{}"))
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: actual.space.id)
        try await eventually { vpn.status(for: actual.space.id) == .connected }
        XCTAssertNil(vpn.authentication)
        let writes = await credentials.writes
        XCTAssertEqual(writes, 1)
    }

    func testSavedLoginOnlyPresentsMissingSecondFactor() async throws {
        let credentials = MemoryVPNCredentials()
        let actual = store(RoutedEngine(), mode: "coordinator-login-mixed", credentials: credentials),
            vpn = actual.spaceVPN
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: true)
        await credentials.save(
            VPNLogin(username: "fixture-user", password: "dummy-password"), connectionID: connection.id,
            scope: VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "{}"))
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: actual.space.id)
        try await eventually { vpn.authentication != nil }
        let form = try XCTUnwrap(vpn.authentication)
        XCTAssertEqual(form.fields.map(\.name), ["otp"])
        XCTAssertTrue(form.fields.allSatisfy { $0.value.isEmpty })
        vpn.answerAuthentication(form.id, values: ["otp": "123456"])
        try await eventually { vpn.status(for: actual.space.id) == .connected }
        let writes = await credentials.writes
        XCTAssertEqual(writes, 1)
    }

    func testOnlyEditorOptInSavesLoginAfterSuccessfulSecondFactor() async throws {
        for remember in [false, true] {
            let credentials = MemoryVPNCredentials()
            let actual = store(RoutedEngine(), mode: "coordinator-login-otp", credentials: credentials),
                vpn = actual.spaceVPN
            defer {
                actual.shutdown();
                try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
            }
            let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: remember)
            vpn.saveConnection(connection)
            vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: actual.space.id)
            try await eventually { vpn.authentication != nil }
            let login = try XCTUnwrap(vpn.authentication)
            vpn.answerAuthentication(login.id, values: ["username": "fixture-user", "password": "dummy-password"])
            try await eventually { vpn.authentication?.fields.first?.name == "otp" }
            let before = await credentials.writes
            XCTAssertEqual(before, 0)
            vpn.answerAuthentication(try XCTUnwrap(vpn.authentication).id, values: ["otp": "123456"])
            try await eventually { vpn.status(for: actual.space.id) == .connected }
            for _ in 0..<100 {
                if await credentials.writes == (remember ? 1 : 0) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let saved = await credentials.read(connection.id)
            XCTAssertEqual(
                saved?.login, remember ? VPNLogin(username: "fixture-user", password: "dummy-password") : nil)
        }
    }

    func testRejectedSavedLoginEndsWithEditInstructionInsteadOfAnotherPasswordForm() async throws {
        let credentials = MemoryVPNCredentials()
        let actual = store(RoutedEngine(), mode: "coordinator-login-rejected", credentials: credentials),
            vpn = actual.spaceVPN
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: true)
        await credentials.save(
            VPNLogin(username: "fixture-user", password: "dummy-password"), connectionID: connection.id,
            scope: VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "{}"))
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: actual.space.id)
        try await eventually { vpn.error != nil }
        XCTAssertEqual(vpn.error, VPNCredentialError.rejected.localizedDescription)
        XCTAssertNil(vpn.authentication)
    }

    func testEditorUpdatesExactStoredScopeAndOptOutRemovesIt() async throws {
        let credentials = MemoryVPNCredentials()
        let actual = store(RoutedEngine(), credentials: credentials), vpn = actual.spaceVPN
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        var connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: true)
        let scope = VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "staff")
        await credentials.save(
            VPNLogin(username: "old-user", password: "old-dummy"), connectionID: connection.id, scope: scope)
        let changed = VPNLogin(username: "new-user", password: "new-dummy")
        let updated = await vpn.saveConnection(connection, savedLogin: changed)
        XCTAssertTrue(updated)
        let record = await credentials.read(connection.id)
        XCTAssertEqual(record, VPNStoredLogin(scope: scope, login: changed))
        var other = connection
        other.gateway = "https://other.invalid"
        let foreign = try await vpn.savedLogin(for: other)
        XCTAssertNil(foreign)
        connection.rememberLogin = false
        let removed = await vpn.saveConnection(connection, savedLogin: nil)
        XCTAssertTrue(removed)
        let remaining = await credentials.read(connection.id)
        XCTAssertNil(remaining)
    }

    func testEstablishedConnectionLossDoesNotBlameSignIn() async throws {
        let actual = store(RoutedEngine(), mode: "coordinator-ended"), vpn = actual.spaceVPN
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid")
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: actual.space.id)
        try await eventually { vpn.error != nil }
        XCTAssertEqual(vpn.error, "The VPN connection to Fixture ended. Connect again to resume.")
    }

    func testDifferentLoginGroupDoesNotReceiveSavedCredentials() async throws {
        let credentials = MemoryVPNCredentials()
        let actual = store(RoutedEngine(), mode: "coordinator-login", credentials: credentials), vpn = actual.spaceVPN
        defer {
            actual.shutdown(); try? FileManager.default.removeItem(at: actual.workspaceURL.deletingLastPathComponent())
        }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: true)
        await credentials.save(
            VPNLogin(username: "other-user", password: "other-dummy"), connectionID: connection.id,
            scope: VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "other-group"))
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: actual.space.id)
        try await eventually { vpn.authentication != nil }
        let form = try XCTUnwrap(vpn.authentication)
        XCTAssertTrue(form.fields.allSatisfy { $0.value.isEmpty })
        vpn.cancelAuthentication(form.id)
    }

    func testFailedConnectionSaveRestoresItsPreviousKeychainEntry() async throws {
        let credentials = MemoryVPNCredentials()
        let actual = store(RoutedEngine(), credentials: credentials), vpn = actual.spaceVPN
        let root = actual.workspaceURL.deletingLastPathComponent()
        defer { actual.shutdown(); try? FileManager.default.removeItem(at: root) }
        let connection = VPNConnection(name: "Fixture", gateway: "https://vpn.invalid", rememberLogin: true)
        let scope = VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "staff")
        let original = VPNLogin(username: "old-user", password: "old-dummy")
        await credentials.save(original, connectionID: connection.id, scope: scope)
        vpn.saveConnection(connection)
        let path = root.appendingPathComponent("vpn.json")
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        let saved = await vpn.saveConnection(
            connection, savedLogin: VPNLogin(username: "new-user", password: "new-dummy"))
        XCTAssertFalse(saved)
        XCTAssertNotNil(vpn.error)
        let record = await credentials.read(connection.id)
        XCTAssertEqual(record, VPNStoredLogin(scope: scope, login: original))
    }
}
