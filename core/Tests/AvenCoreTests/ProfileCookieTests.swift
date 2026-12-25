import AvenCore
import XCTest

final class ProfileCookieTests: XCTestCase {
    private let key = String(repeating: "a", count: 64)

    func testBidirectionalChangesAndEcho() {
        var sync = ProfileCookieCoordinator()
        let one = [key: "one"], two = [key: "two"]
        XCTAssertEqual(sync.reconcile(chromium: one, webKit: [:]), .copy(key, from: .chromium, to: .webKit))
        XCTAssertEqual(sync.reconcile(chromium: one, webKit: one), .settled)
        XCTAssertEqual(sync.reconcile(chromium: one, webKit: two), .copy(key, from: .webKit, to: .chromium))
        XCTAssertEqual(sync.reconcile(chromium: two, webKit: two), .settled)
        XCTAssertEqual(sync.reconcile(chromium: one, webKit: two), .copy(key, from: .chromium, to: .webKit))
        XCTAssertEqual(sync.reconcile(chromium: two, webKit: one), .copy(key, from: .chromium, to: .webKit))
    }

    func testLogoutBeatsRefreshAcrossRestartAndRequiresExplicitNewSignIn() throws {
        let profile = UUID(), host = "video.example.invalid"
        var sync = ProfileCookieCoordinator()
        let both = [key: "initial"], late = [key: "rotated"]
        XCTAssertEqual(sync.reconcile(chromium: both, webKit: both), .settled)
        XCTAssertEqual(sync.reconcile(chromium: late, webKit: [:]), .delete(key, from: .chromium))
        var local = LocalEngineProfiles()
        _ = local.prepare(profile, engine: .webKit)
        XCTAssertTrue(local.record(sync.journal, profile: profile, host: host))
        let data = try JSONEncoder().encode(local)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("rotated"))
        let restored = try JSONDecoder().decode(LocalEngineProfiles.self, from: data)
        XCTAssertNil(restored.journals(UUID())[host])
        sync = ProfileCookieCoordinator(try XCTUnwrap(restored.journals(profile)[host]))
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: late), .delete(key, from: .webKit))
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [:]), .settled)
        XCTAssertEqual(sync.reconcile(chromium: late, webKit: [:]), .delete(key, from: .chromium))
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [:], allowNewSignIn: true), .settled)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: both), .copy(key, from: .webKit, to: .chromium))
    }

    func testExplicitDeleteWinsEvenIfRefreshAlreadyReinserted() {
        var sync = ProfileCookieCoordinator()
        let both = [key: "v"]
        XCTAssertEqual(sync.reconcile(chromium: both, webKit: both), .settled)
        sync.deleted(key, by: .chromium)
        XCTAssertEqual(sync.reconcile(chromium: both, webKit: both), .delete(key, from: .chromium))
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: both), .delete(key, from: .webKit))
    }

    func testConflictingAccountsAndExcludedMetadataNeverOverwrite() {
        var sync = ProfileCookieCoordinator()
        let first = [key: "one"], second = [key: "two"]
        XCTAssertEqual(sync.reconcile(chromium: first, webKit: second), .conflict)
        XCTAssertEqual(sync.reconcile(chromium: first, webKit: ["other": "three"]), .conflict)
        sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile(chromium: first, webKit: first), .settled)
        XCTAssertEqual(sync.reconcile(chromium: second, webKit: [key: "three"]), .conflict)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: first, excluded: [key]), .conflict)
        XCTAssertTrue(sync.journal.revoked.isEmpty)
    }

    func testInitialConflictCannotTurnIntoSignInAfterLogoutOrRestart() throws {
        var sync = ProfileCookieCoordinator()
        let left = [key: "left"], right = [key: "right"]
        XCTAssertEqual(sync.reconcile(chromium: left, webKit: right), .conflict)
        sync.deleted(key, by: .chromium)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: right), .conflict)
        let data = try JSONEncoder().encode(sync.journal)
        sync = ProfileCookieCoordinator(try JSONDecoder().decode(CookieJournal.self, from: data))
        XCTAssertEqual(sync.reconcile(chromium: left, webKit: [:]), .conflict)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: right, allowNewSignIn: true), .conflict)
    }

    func testInterruptedFirstWriteCannotRestoreMissingPeer() {
        var sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [key: "v"]), .copy(key, from: .webKit, to: .chromium))
        sync = ProfileCookieCoordinator(sync.journal)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [key: "v"]), .conflict)
    }
}

extension ProfileCookieTests {
    func testInterruptedWebKitClearCannotReplayJournalAgainstEmptyStore() throws {
        let profile = UUID(), host = "video.example.invalid"
        var sync = ProfileCookieCoordinator()
        _ = sync.reconcile(chromium: [key: "one"], webKit: [key: "one"])
        var mapping = LocalEngineProfiles()
        let store = mapping.prepare(profile, engine: .webKit)
        XCTAssertTrue(mapping.record(sync.journal, profile: profile, host: host))
        mapping.beginRemoval(profile, engine: .webKit)
        var restored = try JSONDecoder().decode(LocalEngineProfiles.self, from: JSONEncoder().encode(mapping))
        XCTAssertEqual(restored.stores(profile)[.webKit], store)
        XCTAssertTrue(restored.removing(profile))
        XCTAssertTrue(restored.journals(profile).isEmpty)
        XCTAssertFalse(restored.record(sync.journal, profile: profile, host: host))
    }
}

extension ProfileCookieTests {
    func testLogoutDuringFirstCopyRemovesVerifiedTargetOnly() {
        let row = [key: "pending"]
        var sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: row), .copy(key, from: .webKit, to: .chromium))
        XCTAssertEqual(sync.reconcile(chromium: row, webKit: [:]), .delete(key, from: .chromium))
        sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile(chromium: row, webKit: [:]), .copy(key, from: .chromium, to: .webKit))
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: row), .delete(key, from: .webKit))
        sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile(chromium: row, webKit: [:]), .copy(key, from: .chromium, to: .webKit))
        XCTAssertEqual(sync.reconcile(chromium: row, webKit: [:]), .conflict)
    }
}

extension ProfileCookieTests {
    func testIncompatiblePairCannotBecomeFirstCopyWhenOneSideSignsOut() {
        var sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [:], excluded: [key]), .settled)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [:], excluded: [key], collisions: [key]), .conflict)
        sync = ProfileCookieCoordinator(sync.journal)
        XCTAssertEqual(sync.reconcile(chromium: [key: "remaining"], webKit: [:]), .conflict)
        XCTAssertEqual(sync.reconcile(chromium: [:], webKit: [key: "remaining"]), .conflict)
    }
}

private extension ProfileCookieCoordinator {
    mutating func reconcile(
        chromium: [String: String], webKit: [String: String], excluded: Set<String> = [],
        collisions: Set<String> = [], allowNewSignIn: Bool = false
    ) -> Step {
        let left = chromium.merging(Dictionary(uniqueKeysWithValues: collisions.map { ($0, "eligible") })) { a, _ in a }
        return reconcile(
            [
                .chromium: .init(revision: 1, versions: left),
                .webKit: .init(revision: 1, versions: webKit, excluded: excluded.union(collisions)),
            ], allowNewSignIn: allowNewSignIn)
    }
}
