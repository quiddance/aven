import AvenCore
import Foundation
import XCTest

@MainActor
final class SiteScriptTests: XCTestCase {
    private let code = "document.body.dataset.fixture = 'ok';"
    private let profile = UUID()

    private func scriptsAt(_ url: URL?) -> SiteScripts {
        // Keep the approval input visible for these portable matching tests.
        SiteScripts(workspace: url, fingerprint: { $0 })
    }

    private func workspace() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root.appendingPathComponent("workspace.json")
    }

    func testOnlyCanonicalHTTPSOriginsCanBeKeys() async throws {
        for origin in [
            "http://example.test", "file:///a", "chrome://settings", "data:text/plain,hello", "https://",
            "https://example.test/a", "https://example.test/", "https://*.example.test", "https://EXAMPLE.test",
            "https://example.test#x", "https://example.test:0", "https://example.test:443",
            "https://example.test:70000",
            "https://user@example.test", "https://example.test?x",
        ] {
            XCTAssertNil(SiteScriptKey(profile: profile, origin: origin), origin)
        }
        for origin in ["https://example.test", "https://example.test:8443", "https://xn--bcher-kva.example"] {
            XCTAssertNotNil(SiteScriptKey(profile: profile, origin: origin))
        }
    }

    func testApprovalSurvivesRestartIsExactAndEditsRevokeIt() async throws {
        let url = workspace()
        let scripts = scriptsAt(url)
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        try scripts.apply(.saveDisabled(code), to: key, replacing: nil)
        XCTAssertNil(scripts.approvedCode(for: key))
        let draft = try XCTUnwrap(scripts.entry(for: key))
        try scripts.apply(.confirmed(code), to: key, replacing: draft)
        XCTAssertEqual(scripts.approvedCode(for: key), code)
        XCTAssertThrowsError(try scripts.apply(.confirmed("stale"), to: key, replacing: draft))
        XCTAssertEqual(scripts.approvedCode(for: key), code)
        for other in [
            SiteScriptKey(profile: UUID(), origin: key.origin),
            SiteScriptKey(profile: profile, origin: "https://shop.example.test"),
            SiteScriptKey(profile: profile, origin: "https://example.test:8080"),
        ] {
            XCTAssertNil(scripts.approvedCode(for: try XCTUnwrap(other)))
        }
        let restored = scriptsAt(url)
        XCTAssertEqual(restored.entry(for: key)?.code, code)
        XCTAssertEqual(restored.approvedCode(for: key), code)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try scripts.apply(.saveDisabled("edited"), to: key, replacing: scripts.entry(for: key))
        XCTAssertNil(scripts.approvedCode(for: key))
        XCTAssertNil(scriptsAt(url).approvedCode(for: key))
        try scripts.apply(.confirmed(code), to: key, replacing: scripts.entry(for: key))
        try scripts.apply(.delete, to: key, replacing: scripts.entry(for: key))
        XCTAssertTrue(scriptsAt(url).list(profile: profile).isEmpty)
    }

    func testOldDraftAndMismatchedApprovalNeverAutoRun() async throws {
        let url = workspace()
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://www.example.test:8080"))
        XCTAssertEqual(key.appearanceHost, "example.test")
        let storage = scriptsAt(url)
        try storage.apply(.confirmed(code), to: key, replacing: nil)
        let file = url.appendingPathExtension("site-scripts").appendingPathComponent("drafts.json")
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        let entry = try XCTUnwrap((raw as? [[String: Any]])?.first)
        for change in ["legacy", "source", "profile", "origin"] {
            var edited = entry
            var target = try XCTUnwrap(edited["key"] as? [String: Any])
            switch change {
            case "legacy": edited["approval"] = nil
            case "source": edited["code"] = code + " "
            case "profile": target["profile"] = UUID().uuidString
            default: target["origin"] = "https://example.test"
            }
            edited["key"] = target
            try JSONSerialization.data(withJSONObject: [edited]).write(to: file)
            let reopened = scriptsAt(url)
            let id = try XCTUnwrap(UUID(uuidString: try XCTUnwrap(target["profile"] as? String)))
            let loaded = try XCTUnwrap(reopened.list(profile: id).first)
            XCTAssertFalse(loaded.enabled)
            XCTAssertNil(reopened.approvedCode(for: loaded.key))
        }
    }

    func testRunChecksExactBytesAndRevisionWithoutSaving() async throws {
        let url = workspace()
        let scripts = scriptsAt(url)
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let first = "'é'"
        let edited = "'e\u{301}'"
        XCTAssertEqual(try scripts.runDecision(first, for: key, original: nil), .confirm)
        XCTAssertEqual(try scripts.runDecision(first, for: key, original: nil, confirmed: first), .dispatch)
        XCTAssertNil(scripts.entry(for: key))
        try scripts.apply(.confirmed(first), to: key, replacing: nil)
        let entry = scripts.entry(for: key)
        XCTAssertEqual(try scripts.runDecision(first, for: key, original: entry), .dispatch)
        XCTAssertEqual(try scripts.runDecision(edited, for: key, original: entry, confirmed: first), .confirm)
        XCTAssertEqual(try scripts.runDecision(edited, for: key, original: entry, confirmed: edited), .dispatch)
        XCTAssertEqual(scriptsAt(url).approvedCode(for: key)?.utf8.count, first.utf8.count)
        try scripts.apply(.disable, to: key, replacing: entry)
        XCTAssertThrowsError(try scripts.runDecision(first, for: key, original: entry, confirmed: first))
        XCTAssertThrowsError(try scripts.runDecision("", for: key, original: scripts.entry(for: key)))
    }

    func testInvalidInputAndUnavailableStorageNeverGrantPermission() async throws {
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let location = workspace()
        let scripts = scriptsAt(location)
        for text in ["", " \n", "a\0b", String(repeating: "é", count: 50_001)] {
            XCTAssertThrowsError(try scripts.apply(.confirmed(text), to: key, replacing: nil))
        }
        XCTAssertTrue(SiteScripts.valid(String(repeating: "é", count: 50_000)))
        XCTAssertNil(scripts.approvedCode(for: key))
        XCTAssertThrowsError(try scriptsAt(nil).apply(.confirmed(code), to: key, replacing: nil))
        try FileManager.default.createDirectory(
            at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: location.appendingPathExtension("site-scripts"))
        XCTAssertThrowsError(try scripts.apply(.confirmed(code), to: key, replacing: nil))
        XCTAssertNil(scripts.approvedCode(for: key))
    }

    func testDamagedStorageDoesNotReportAProfileCleanupAsSuccessful() async throws {
        let location = workspace()
        let directory = location.appendingPathExtension("site-scripts")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("drafts.json")
        let invalid = Data("invalid".utf8)
        try invalid.write(to: file)
        let scripts = scriptsAt(location)
        XCTAssertFalse(scripts.available)
        XCTAssertThrowsError(try scripts.removeProfile(profile))
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testDisableAndRemoveProfileLeaveOtherEntriesUntouched() async throws {
        let url = workspace()
        let scripts = scriptsAt(url)
        let first = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let second = try XCTUnwrap(SiteScriptKey(profile: UUID(), origin: first.origin))
        for key in [first, second] { try scripts.apply(.confirmed(code), to: key, replacing: nil) }
        try scripts.apply(.disable, to: first, replacing: scripts.entry(for: first))
        XCTAssertNil(scripts.approvedCode(for: first))
        XCTAssertEqual(scripts.entry(for: first)?.code, code)
        XCTAssertNil(scriptsAt(url).approvedCode(for: first))
        XCTAssertEqual(scriptsAt(url).approvedCode(for: second), code)
        try scripts.removeProfile(profile)
        let restored = scriptsAt(url)
        XCTAssertNil(restored.entry(for: first))
        XCTAssertEqual(restored.entry(for: second)?.code, code)
        XCTAssertEqual(scripts.approvedCode(for: second), code)
    }

    func testClientsWithoutPersistentConsentStillReopenDisabled() throws {
        let location = workspace()
        let scripts = SiteScripts(workspace: location)
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        try scripts.apply(.confirmed(code), to: key, replacing: nil)
        XCTAssertEqual(scripts.approvedCode(for: key), code)
        XCTAssertNil(SiteScripts(workspace: location).approvedCode(for: key))
        let persistent = scriptsAt(location)
        XCTAssertNil(persistent.approvedCode(for: key))
        try persistent.apply(.confirmed(code), to: key, replacing: persistent.entry(for: key))
        XCTAssertFalse(SiteScripts(workspace: location).available)
        XCTAssertEqual(scriptsAt(location).approvedCode(for: key), code)
    }

    func testFailedRevocationBlocksDispatchUntilRetry() throws {
        let location = workspace()
        let scripts = scriptsAt(location)
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        try scripts.apply(.confirmed(code), to: key, replacing: nil)
        let folder = location.appendingPathExtension("site-scripts")
        let backup = location.appendingPathExtension("original")
        let files = FileManager.default
        try files.moveItem(at: folder, to: backup)
        try Data().write(to: folder)
        for change in [SiteScripts.Change.disable, .delete] {
            XCTAssertThrowsError(try scripts.apply(change, to: key, replacing: scripts.entry(for: key))) {
                XCTAssertEqual($0 as? SiteScripts.Failure, .revocationNotSaved)
            }
            XCTAssertNil(scripts.approvedCode(for: key))
            XCTAssertTrue(scripts.pendingRevocations.contains(key))
        }
        try files.removeItem(at: folder)
        try files.moveItem(at: backup, to: folder)
        XCTAssertEqual(scriptsAt(location).approvedCode(for: key), code)
        try scripts.apply(.disable, to: key, replacing: scripts.entry(for: key))
        XCTAssertTrue(scripts.pendingRevocations.isEmpty)
        XCTAssertNil(scriptsAt(location).approvedCode(for: key))
    }

    func testFailedSessionDraftEditPreservesRevisionButFailedDeleteRevokes() throws {
        let location = workspace()
        let scripts = SiteScripts(workspace: location)
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        try scripts.apply(.confirmed(code), to: key, replacing: nil)
        let original = try XCTUnwrap(scripts.entry(for: key))
        let folder = location.appendingPathExtension("site-scripts")
        try FileManager.default.moveItem(at: folder, to: location.appendingPathExtension("backup"))
        try Data().write(to: folder)
        XCTAssertThrowsError(try scripts.apply(.saveDisabled("edited"), to: key, replacing: original))
        XCTAssertEqual(scripts.entry(for: key), original)
        XCTAssertEqual(scripts.approvedCode(for: key), code)
        XCTAssertThrowsError(try scripts.apply(.delete, to: key, replacing: original))
        XCTAssertNil(scripts.approvedCode(for: key))
    }

    func testOfflineProfileCleanupKeepsOtherApprovalsWithoutFingerprintProvider() throws {
        let location = workspace()
        let scripts = scriptsAt(location)
        let first = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let other = try XCTUnwrap(SiteScriptKey(profile: UUID(), origin: first.origin))
        for key in [first, other] { try scripts.apply(.confirmed(code), to: key, replacing: nil) }
        let offline = SiteScripts(workspace: location)
        XCTAssertFalse(offline.available)
        try offline.removeProfile(UUID())
        try offline.removeProfile(first.profile)
        let reopened = scriptsAt(location)
        XCTAssertNil(reopened.entry(for: first))
        XCTAssertEqual(reopened.approvedCode(for: other), code)
    }
}
