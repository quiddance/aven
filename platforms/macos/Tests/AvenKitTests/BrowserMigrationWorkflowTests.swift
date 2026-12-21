import AvenCore
import Foundation
import XCTest

@testable import AvenKit

final class BrowserMigrationWorkflowTests: XCTestCase {
    private func scratch() throws -> URL {
        let base =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let root = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    func testSetupUsesExactProfilesAndKeepsSiteExceptions() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        XCTAssertEqual(BrowserMigrationOptions().searchEngine, .duckDuckGo)
        let imported = try XCTUnwrap(store.createProfile("Imported"))
        let unrelated = try XCTUnwrap(store.createProfile("Unrelated"))
        store.updateProfilePreferences(unrelated) { $0.searchEngine = .google }
        try store.setSiteBlockingException(.init(host: "example.test", allowAds: true))
        var applied = Set<String>()
        engine.profileSettingsHandler = { id, changes in
            applied.insert(id)
            return ["searchKeyword": changes["searchKeyword"] ?? "duckduckgo.com"]
        }
        var options = BrowserMigrationOptions()
        options.blockAds = false; options.searchEngine = .brave
        let current = store.space.profileID
        try await store.applyMigrationOptions(options, profiles: [current, imported])
        XCTAssertEqual(applied, [current.uuidString, imported.uuidString])
        XCTAssertEqual(store.profilePreferences(current).searchEngine, .brave)
        XCTAssertEqual(store.profilePreferences(imported).searchEngine, .brave)
        XCTAssertEqual(store.profilePreferences(unrelated).searchEngine, .google)
        XCTAssertFalse(store.preferences.contentBlocking.blockAds)
        XCTAssertTrue(store.preferences.contentBlocking.exception(for: "example.test").allowAds)
        XCTAssertFalse(engine.blocksAds)
        XCTAssertTrue(engine.blocksTrackers)
        XCTAssertEqual(try Workspace.load(from: store.workspaceURL).profiles, store.workspace.profiles)
    }

    @MainActor
    func testMissingProfilesRefuseSetupAndNativeFailureRemainsExplicit() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: TestEngine(), stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        do {
            try await store.applyMigrationOptions(.init(), profiles: [UUID()]); XCTFail("Missing target accepted")
        } catch { XCTAssertEqual(store.workspace, before) }
        var options = BrowserMigrationOptions(); options.searchEngine = .ecosia
        do {
            try await store.applyMigrationOptions(options, profiles: [store.space.profileID]);
            XCTFail("Native failure hidden")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Preferences were saved")) }
        XCTAssertEqual(store.profilePreferences(store.space.profileID).searchEngine, .ecosia)
    }

    func testProgressCountsAllProfilesAndOnlyChosenExtensions() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = String(repeating: "a", count: 32)
        for profile in ["Default", "Profile 2"] {
            let folder = root.appendingPathComponent("Application Support/Dia/User Data/\(profile)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["History", "Login Data", "Cookies"] {
                try Data([1]).write(to: folder.appendingPathComponent(name))
            }
            let data: [String: Any] = [
                "extensions": [
                    "settings": [id: ["manifest": ["name": "Fixture"], "from_webstore": true, "location": 1]]
                ]
            ]
            try JSONSerialization.data(withJSONObject: data).write(
                to: folder.appendingPathComponent("Secure Preferences"))
        }
        let source = LocalBrowserImport(source: .dia, library: root, includeProfileData: true)
        var progress = BrowserImportProgress(
            source: source, categories: [.history, .passwords, .cookies, .extensions], extensions: ["Profile 2/\(id)"])
        XCTAssertEqual(progress.rows.map(\.total), [2, 2, 2, 1])
        XCTAssertFalse(progress.rows.contains { $0.id == .setup })
        progress.receive(.authorizing([.passwords, .cookies]))
        XCTAssertEqual(progress.rows.filter(\.authorizing).count, 2)
        progress.receive(.authorized([.passwords, .cookies], granted: false))
        XCTAssertTrue(
            progress.rows.filter { [.category(.passwords), .category(.cookies)].contains($0.id) }.allSatisfy {
                $0.complete && $0.failures == 2
            })
        progress.receive(.started(.category(.history)))
        progress.receive(.finished(.category(.history), failed: false))
        XCTAssertFalse(progress.rows[0].complete)
        XCTAssertEqual(progress.rows[0].finished, 1)
        progress.receive(.started(.category(.history)))
        progress.receive(.finished(.category(.history), failed: true))
        progress.receive(.finished(.category(.history), failed: true))
        XCTAssertTrue(progress.rows[0].complete)
        XCTAssertEqual(progress.rows[0].failures, 1)
        XCTAssertEqual(BrowserImportProgress(source: nil, categories: [], extensions: []).rows.map(\.id), [.setup])
    }
}
