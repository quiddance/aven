import AvenCore
import Foundation
import XCTest

@MainActor
final class SiteScriptTests: XCTestCase {
    private let code = "document.body.dataset.fixture = 'ok';"
    private let profile = UUID()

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

    func testApprovalIsSessionLocalAndExactAndEditsRevokeIt() async throws {
        let url = workspace()
        let scripts = SiteScripts(workspace: url)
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
        let restored = SiteScripts(workspace: url)
        XCTAssertEqual(restored.entry(for: key)?.code, code)
        XCTAssertNil(restored.approvedCode(for: key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try scripts.apply(.saveDisabled("edited"), to: key, replacing: scripts.entry(for: key))
        XCTAssertNil(scripts.approvedCode(for: key))
        try scripts.apply(.delete, to: key, replacing: scripts.entry(for: key))
        XCTAssertTrue(SiteScripts(workspace: url).list(profile: profile).isEmpty)
    }

    func testInvalidInputAndUnavailableStorageNeverGrantPermission() async throws {
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let location = workspace()
        let scripts = SiteScripts(workspace: location)
        for text in ["", " \n", "a\0b", String(repeating: "é", count: 50_001)] {
            XCTAssertThrowsError(try scripts.apply(.confirmed(text), to: key, replacing: nil))
        }
        XCTAssertTrue(SiteScripts.valid(String(repeating: "é", count: 50_000)))
        XCTAssertNil(scripts.approvedCode(for: key))
        XCTAssertThrowsError(try SiteScripts(workspace: nil).apply(.confirmed(code), to: key, replacing: nil))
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
        let scripts = SiteScripts(workspace: location)
        XCTAssertFalse(scripts.available)
        XCTAssertThrowsError(try scripts.removeProfile(profile))
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testDisableAndRemoveProfileLeaveOtherEntriesUntouched() async throws {
        let url = workspace()
        let scripts = SiteScripts(workspace: url)
        let first = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let second = try XCTUnwrap(SiteScriptKey(profile: UUID(), origin: first.origin))
        for key in [first, second] { try scripts.apply(.confirmed(code), to: key, replacing: nil) }
        try scripts.apply(.disable, to: first, replacing: scripts.entry(for: first))
        XCTAssertNil(scripts.approvedCode(for: first))
        XCTAssertEqual(scripts.entry(for: first)?.code, code)
        try scripts.removeProfile(profile)
        let restored = SiteScripts(workspace: url)
        XCTAssertNil(restored.entry(for: first))
        XCTAssertEqual(restored.entry(for: second)?.code, code)
        XCTAssertEqual(scripts.approvedCode(for: second), code)
    }
}
