import AvenCore
import XCTest

@MainActor
private final class MemoryProfileAdapter: ProfileEngineAdapter {
    let replica: ProfileReplica
    let host: String
    var versions: [String: String] = [:]
    var excluded = Set<String>()
    var writes = 0
    var invalidated = false
    var revision: UInt = 0
    var unavailable = false

    init(profile: UUID, engine: BrowserEngine, host: String = "video.example.invalid") {
        replica = ProfileReplica(profile: profile, engine: engine, store: UUID())
        self.host = host
    }

    func scan(_ reply: @escaping (ProfileCookieSnapshot?) -> Void) {
        revision += 1
        reply(unavailable ? nil : .init(revision: revision, versions: versions, excluded: excluded))
    }

    func apply(
        key: String, revision: UInt, source: ProfileEngineAdapter?, sourceRevision: UInt,
        reply: @escaping (Bool) -> Void
    ) {
        guard self.revision == revision, !invalidated else { reply(false); return }
        if let source {
            guard let origin = source as? MemoryProfileAdapter, sourceRevision == origin.revision,
                origin.replica.profile == replica.profile, origin.host == host,
                let version = origin.versions[key]
            else { reply(false); return }
            versions[key] = version
        } else {
            versions.removeValue(forKey: key)
        }
        writes += 1
        reply(true)
    }

    func discardSnapshot() { revision += 1 }
    func invalidate() { invalidated = true }
}

@MainActor
final class AvenProfileCoordinatorTests: XCTestCase {
    private let third = BrowserEngine(rawValue: "test-driver")!
    private let key = String(repeating: "a", count: 64)
    private let host = "video.example.invalid"

    private func synchronize(_ session: ProfileCookieSession, resume: Bool = false) async -> Bool {
        await withCheckedContinuation { continuation in
            session.synchronize(allowNewSignIn: resume) { continuation.resume(returning: $0) }
        }
    }

    func testSuccessfulScansDistinguishEmptyExcludedAndPartialCoverage() async throws {
        let owner = AvenProfileCoordinator(id: UUID())
        let first = MemoryProfileAdapter(profile: owner.id, engine: .chromium)
        let second = MemoryProfileAdapter(profile: owner.id, engine: .webKit)
        XCTAssertTrue(owner.register(first.replica))
        XCTAssertTrue(owner.register(second.replica))
        let session = try XCTUnwrap(
            owner.session(
                host: host, journal: CookieJournal(), allowed: { true }, persist: { _ in true },
                status: { _ in }, connect: { _, complete in complete([first, second]) }))
        XCTAssertNil(session.coverage)
        session.synchronize { XCTAssertTrue($0) }
        XCTAssertEqual(session.coverage, .empty)
        first.excluded.insert(String(repeating: "b", count: 64))
        session.synchronize { XCTAssertTrue($0) }
        XCTAssertEqual(session.coverage, .excluded)
        first.versions[key] = "fixture"
        second.versions = first.versions
        session.synchronize { XCTAssertTrue($0) }
        XCTAssertEqual(session.coverage, .partial)
        first.excluded = []
        session.synchronize { XCTAssertTrue($0) }
        XCTAssertEqual(session.coverage, .matched)
        XCTAssertEqual(first.writes + second.writes, 0)
        second.unavailable = true
        session.synchronize { XCTAssertFalse($0) }
        XCTAssertNil(session.coverage)
    }

    func testThreeAdaptersShareOneSessionAndConvergeInAllDirections() async throws {
        let profile = AvenProfile(name: "Personal")
        let owner = AvenProfileCoordinator(id: profile.id)
        let endpoints = [third, .webKit, .chromium].map { MemoryProfileAdapter(profile: profile.id, engine: $0) }
        for endpoint in endpoints { XCTAssertTrue(owner.register(endpoint.replica)) }
        var journal = CookieJournal()
        let session = try XCTUnwrap(
            owner.session(
                host: host, journal: journal, allowed: { true },
                persist: {
                    journal = $0; return true
                },
                status: { _ in }, connect: { _, complete in complete(endpoints) }))
        let second = owner.session(
            host: host, journal: journal, allowed: { true }, persist: { _ in true },
            status: { _ in }, connect: { _, _ in XCTFail("Second tab opened a duplicate session") })
        XCTAssertTrue(session === second)
        for (index, endpoint) in endpoints.enumerated() {
            endpoint.versions[key] = "version-\(index)"
            let ok = await synchronize(session)
            XCTAssertTrue(ok)
            XCTAssertTrue(endpoints.allSatisfy { $0.versions[key] == "version-\(index)" })
            XCTAssertEqual(endpoints.map(\.writes).reduce(0, +), (index + 1) * 2)
        }
        endpoints[0].versions.removeAll()
        endpoints[1].versions[key] = "late"
        let loggedOut = await synchronize(session)
        XCTAssertTrue(loggedOut)
        XCTAssertTrue(endpoints.allSatisfy { $0.versions.isEmpty })
        XCTAssertTrue(journal.revoked.contains(key))
        endpoints[2].versions[key] = "late"
        let cleared = await synchronize(session, resume: true)
        XCTAssertTrue(cleared)
        XCTAssertTrue(endpoints.allSatisfy { $0.versions.isEmpty })
        XCTAssertTrue(journal.revoked.isEmpty)
        owner.stop()
        XCTAssertTrue(endpoints.allSatisfy(\.invalidated))
    }

    func testJoiningIsNotLogoutAndAbsentOrFailedReplicaIsNotAnEmptyStore() async throws {
        let owner = AvenProfileCoordinator(id: UUID())
        let endpoints = [BrowserEngine.chromium, .webKit, third].map {
            MemoryProfileAdapter(profile: owner.id, engine: $0)
        }
        var sync = ProfileCookieCoordinator()
        let snapshot = ProfileCookieSnapshot(revision: 1, versions: [key: "original"])
        XCTAssertEqual(sync.reconcile([.chromium: snapshot, .webKit: snapshot]), .settled)
        var journal = sync.journal
        for endpoint in endpoints { owner.register(endpoint.replica) }
        endpoints[0].versions = snapshot.versions
        endpoints[1].versions = snapshot.versions
        let session = try XCTUnwrap(
            owner.session(
                host: host, journal: journal, allowed: { true },
                persist: {
                    journal = $0; return true
                },
                status: { _ in }, connect: { _, complete in complete(endpoints) }))
        let joined = await synchronize(session)
        XCTAssertTrue(joined)
        XCTAssertEqual(endpoints[2].versions, snapshot.versions)
        XCTAssertEqual(endpoints.map(\.writes), [0, 0, 1])
        let restored = try JSONDecoder().decode(CookieJournal.self, from: JSONEncoder().encode(journal))
        sync = ProfileCookieCoordinator(restored)
        XCTAssertEqual(sync.reconcile([.chromium: snapshot, .webKit: snapshot]), .conflict)
        endpoints[2].unavailable = true
        let result = await synchronize(session)
        XCTAssertFalse(result)
        XCTAssertTrue(session.stopped)
        XCTAssertEqual(endpoints.map(\.writes), [0, 0, 1])
        XCTAssertTrue(journal.revoked.isEmpty)
    }

    func testRejectsWrongProfileDuplicateStoreMissingAndMisboundEndpoints() async throws {
        let owner = AvenProfileCoordinator(id: UUID())
        let endpoint = MemoryProfileAdapter(profile: owner.id, engine: third)
        XCTAssertTrue(owner.register(endpoint.replica))
        XCTAssertFalse(owner.register(.init(profile: UUID(), engine: .webKit, store: UUID())))
        XCTAssertFalse(owner.register(.init(profile: owner.id, engine: .webKit, store: endpoint.replica.store)))
        XCTAssertFalse(owner.register(.init(profile: owner.id, engine: third, store: UUID())))
        for endpoints in [[], [MemoryProfileAdapter(profile: UUID(), engine: third)], [endpoint, endpoint]] {
            let session = try XCTUnwrap(
                owner.session(
                    host: host, journal: CookieJournal(), allowed: { true }, persist: { _ in true },
                    status: { _ in }, connect: { _, complete in complete(endpoints) }))
            XCTAssertTrue(session.stopped)
            XCTAssertTrue(endpoints.allSatisfy(\.invalidated))
        }
    }

    func testMultipleRotationsDuringFanOutAndDivergentUpdates() async {
        var sync = ProfileCookieCoordinator()
        func step(_ a: String, _ b: String, _ c: String) -> ProfileCookieCoordinator.Step {
            sync.reconcile([
                .chromium: .init(revision: 1, versions: [key: a]),
                third: .init(revision: 1, versions: [key: b]),
                .webKit: .init(revision: 1, versions: [key: c]),
            ])
        }
        XCTAssertEqual(step("a", "a", "a"), .settled)
        XCTAssertEqual(step("b", "a", "a"), .copy(key, from: .chromium, to: third))
        XCTAssertEqual(step("c", "b", "a"), .copy(key, from: .chromium, to: third))
        XCTAssertEqual(step("c", "c", "a"), .copy(key, from: .chromium, to: .webKit))
        XCTAssertEqual(step("c", "c", "c"), .settled)
        XCTAssertEqual(step("d", "e", "c"), .conflict)
    }

    func testLegacyProfileSidecarKeepsStoreJournalAndRoutingDuringUpgrade() async throws {
        let id = UUID(), webKit = UUID()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let legacy = """
            {"replicas":["\(id)",{"webKit":"\(webKit)","rules":{"suggestPlayback":true,"automatic":["\(host)"]},
            "journals":{"\(host)":{"linked":["\(key)"],"revoked":["\(key)"],"disputed":false}}}]}
            """
        try Data(legacy.utf8).write(to: file)
        var local = try LocalEngineProfiles.read(file)
        XCTAssertEqual(local.stores(id), [.chromium: id, .webKit: webKit])
        let store = local.prepare(id, engine: third)
        XCTAssertNotEqual(store, webKit)
        try local.write(file)
        let restored = try LocalEngineProfiles.read(file)
        XCTAssertEqual(restored.stores(id)[third], store)
        XCTAssertEqual(restored.rules(id).automatic, [host])
        XCTAssertEqual(restored.journals(id)[host]?.revoked, [key])
    }
}

extension AvenProfileCoordinatorTests {
    func testRemovingOneOfThreeEnginesPreservesOtherOwnersAndLogout() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var mapping = LocalEngineProfiles()
        let profile = UUID()
        _ = mapping.prepare(profile, engine: .webKit)
        let retained = mapping.prepare(profile, engine: third)
        let live = ProfileCookieSnapshot(revision: 1, versions: [key: "active"])
        let empty = ProfileCookieSnapshot(revision: 1, versions: [:])
        var sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live, third: live]), .settled)
        sync.deleted(key, by: .chromium)
        XCTAssertTrue(mapping.record(sync.journal, profile: profile, host: host))
        mapping.beginRemoval(profile, engine: .webKit)
        try mapping.write(file)
        var restored = try LocalEngineProfiles.read(file)
        restored.finishRemoval(profile, engine: .webKit)
        XCTAssertEqual(restored.stores(profile), [.chromium: profile, third: retained])
        sync = ProfileCookieCoordinator(try XCTUnwrap(restored.journals(profile)[host]))
        XCTAssertEqual(sync.reconcile([.chromium: empty, third: live]), .delete(key, from: third))
    }

    func testLogoutDoesNotDeleteAnUnlinkedNewcomersIndependentAccount() async {
        let live = ProfileCookieSnapshot(revision: 1, versions: [key: "active"])
        let other = ProfileCookieSnapshot(revision: 1, versions: [key: "other"])
        let empty = ProfileCookieSnapshot(revision: 1, versions: [:])
        var sync = ProfileCookieCoordinator()
        XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live]), .settled)
        XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live, third: other]), .conflict)
        XCTAssertEqual(sync.reconcile([.chromium: empty, .webKit: live, third: other]), .delete(key, from: .webKit))
        XCTAssertEqual(sync.reconcile([.chromium: empty, .webKit: empty, third: other]), .conflict)
    }
}

extension AvenProfileCoordinatorTests {
    func testInterruptedJoinProtectsIndependentAccountButPropagatesKnownLogout() async {
        let live = ProfileCookieSnapshot(revision: 1, versions: [key: "original"])
        let other = ProfileCookieSnapshot(revision: 1, versions: [key: "independent"])
        let empty = ProfileCookieSnapshot(revision: 1, versions: [:])
        for explicit in [true, false] {
            for newcomer in [empty, other] {
                var sync = ProfileCookieCoordinator()
                XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live]), .settled)
                XCTAssertEqual(
                    sync.reconcile([.chromium: live, .webKit: live, third: empty]),
                    .copy(key, from: .chromium, to: third))
                sync = ProfileCookieCoordinator(sync.journal)
                if explicit { sync.deleted(key, by: .chromium) }
                XCTAssertEqual(
                    sync.reconcile([.chromium: empty, .webKit: live, third: newcomer]),
                    .delete(key, from: .webKit))
                XCTAssertEqual(
                    sync.reconcile([.chromium: empty, .webKit: empty, third: newcomer]),
                    newcomer.versions.isEmpty ? .settled : .conflict)
            }
        }
    }

    func testIndependentFirstDestinationIsNeverEnrolledByPresenceAlone() async {
        let a = ProfileCookieSnapshot(revision: 1, versions: [key: "first"])
        let b = ProfileCookieSnapshot(revision: 1, versions: [key: "other"])
        let empty = ProfileCookieSnapshot(revision: 1, versions: [:])
        for restart in [true, false] {
            var sync = ProfileCookieCoordinator()
            XCTAssertEqual(sync.reconcile([.chromium: a, .webKit: empty]), .copy(key, from: .chromium, to: .webKit))
            if restart { sync = ProfileCookieCoordinator(sync.journal) }
            XCTAssertEqual(sync.reconcile([.chromium: a, .webKit: b]), .conflict)
            sync.deleted(key, by: .webKit)
            XCTAssertEqual(sync.reconcile([.chromium: a, .webKit: empty]), .conflict)
            sync.deleted(key, by: .chromium)
            XCTAssertEqual(sync.reconcile([.chromium: empty, .webKit: b]), .conflict)
        }
    }

    func testRemovalRetryIsBoundToTheOriginalEngine() async {
        let profile = UUID()
        var mapping = LocalEngineProfiles()
        let retained = mapping.prepare(profile, engine: .webKit)
        _ = mapping.prepare(profile, engine: third)
        XCTAssertTrue(mapping.beginRemoval(profile, engine: third))
        XCTAssertFalse(mapping.beginRemoval(profile, engine: .webKit))
        mapping.finishRemoval(profile, engine: .webKit)
        XCTAssertEqual(mapping.stores(profile)[.webKit], retained)
        XCTAssertEqual(mapping.removalTarget(profile), third)
        XCTAssertTrue(mapping.beginRemoval(profile, engine: third))
    }
}

extension AvenProfileCoordinatorTests {
    func testIncompatibleJoinStaysDisputedWithoutBlockingEstablishedLogout() async {
        let live = ProfileCookieSnapshot(revision: 1, versions: [key: "active"], policies: [key: "lax"])
        let excluded = ProfileCookieSnapshot(revision: 1, versions: [:], excluded: [key])
        let different = ProfileCookieSnapshot(revision: 1, versions: [key: "other"], policies: [key: "strict"])
        let empty = ProfileCookieSnapshot(revision: 1, versions: [:])
        for newcomer in [excluded, different] {
            var sync = ProfileCookieCoordinator()
            XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live]), .settled)
            XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live, third: newcomer]), .conflict)
            sync = ProfileCookieCoordinator(sync.journal)
            XCTAssertEqual(sync.reconcile([.chromium: live, .webKit: live, third: empty]), .conflict)
            XCTAssertEqual(
                sync.reconcile([.chromium: empty, .webKit: live, third: newcomer]), .delete(key, from: .webKit))
        }
    }
}

extension AvenProfileCoordinatorTests {
    func testDirectionlessLegacyInstallDoesNotAuthorizePeerLogout() async throws {
        let data = Data(
            """
            {"linked":["\(key)"],"installing":"\(key)","revoked":[],"disputed":false}
            """.utf8)
        let a = ProfileCookieSnapshot(revision: 1, versions: [key: "original"])
        let b = ProfileCookieSnapshot(revision: 1, versions: [key: "other"])
        let empty = ProfileCookieSnapshot(revision: 1, versions: [:])
        let journal = try JSONDecoder().decode(CookieJournal.self, from: data)
        for firstScan in [true, false] {
            var sync = ProfileCookieCoordinator(journal)
            if firstScan { XCTAssertEqual(sync.reconcile([.chromium: a, .webKit: b]), .conflict) }
            sync.deleted(key, by: .chromium)
            XCTAssertEqual(sync.reconcile([.chromium: empty, .webKit: b]), .conflict)
            XCTAssertTrue(sync.journal.revoked.isEmpty)
        }
        var confirmed = ProfileCookieCoordinator(journal)
        XCTAssertEqual(confirmed.reconcile([.chromium: a, .webKit: a]), .settled)
        confirmed.deleted(key, by: .chromium)
        XCTAssertEqual(confirmed.reconcile([.chromium: empty, .webKit: a]), .delete(key, from: .webKit))
    }
}
