import AvenBridge
import AvenCore
import WebKit
import XCTest
@testable import AvenKit

@MainActor
class PlaybackTestEngine: TestEngine {
    let replica = TestReplica()

    @objc(connectProfileReplicas:host:store:changed:reply:)
    func connectReplicas(
        profile: String, host: String, store: WKWebsiteDataStore,
        changed: @escaping (String, String?) -> Void, reply: @escaping ([String: AVProfileCookieReplica]) -> Void
    ) {
        XCTAssertFalse(store.isPersistent)
        replica.changed = { changed("chromium", $0) }
        reply(replica.endpoints())
    }
}

@MainActor
final class TestReplica {
    enum Mutation { case copyToChromium, copyToWebKit, deleteChromium, deleteWebKit }
    var changed: ((String?) -> Void)?
    var chromium: [String: String] = [:]
    var webKit: [String: String] = [:]
    var mutations: [Mutation] = []
    var delay = false
    var pending: AVReplicaSnapshot?
    var invalidated = false

    func endpoints() -> [String: AVProfileCookieReplica] {
        ["chromium": Endpoint(self, .chromium), "webKit": Endpoint(self, .webKit)]
    }

    func session(persist: @escaping (CookieJournal) -> Bool = { _ in true }) -> ProfileCookieSession {
        let owner = AvenProfileCoordinator(id: UUID())
        for engine in [BrowserEngine.chromium, .webKit] {
            owner.register(.init(profile: owner.id, engine: engine, store: UUID()))
        }
        return owner.session(
            host: "video.example.invalid", journal: CookieJournal(),
            allowed: { true }, persist: persist, status: { _ in }
        ) { notify, reply in
            changed = { notify(.chromium, $0) }
            reply(
                endpoints().map { name, endpoint in
                    NativeProfileAdapter(
                        replica: owner.replicas[BrowserEngine(rawValue: name)!]!,
                        host: "video.example.invalid", endpoint: endpoint)
                })
        }!
    }

    @MainActor
    private final class Endpoint: NSObject, AVProfileCookieReplica {
        let state: TestReplica
        let engine: BrowserEngine
        init(_ state: TestReplica, _ engine: BrowserEngine) {
            self.state = state
            self.engine = engine
        }

        func scan(_ reply: @escaping AVReplicaSnapshot) {
            let values = engine == .chromium ? state.chromium : state.webKit
            if state.delay && engine == .chromium {
                state.pending = reply
            } else {
                reply(1, values, values.mapValues { _ in "strict" }, [])
            }
        }

        func apply(
            key: String, revision: UInt, source: AVProfileCookieReplica?, sourceRevision: UInt,
            reply: @escaping (Bool) -> Void
        ) {
            XCTAssertEqual(revision, 1)
            XCTAssertEqual(sourceRevision, source == nil ? 0 : 1)
            if engine == .chromium {
                state.mutations.append(source == nil ? .deleteChromium : .copyToChromium)
                state.chromium[key] = source == nil ? nil : state.webKit[key]
            } else {
                state.mutations.append(source == nil ? .deleteWebKit : .copyToWebKit)
                state.webKit[key] = source == nil ? nil : state.chromium[key]
            }
            state.changed?(engine == .chromium && source == nil ? key : nil)
            reply(true)
        }

        func discardSnapshot() {}
        func invalidate() { state.invalidated = true }
    }
}

@MainActor
final class ProfileCookieSessionTests: XCTestCase {
    private let key = String(repeating: "b", count: 64)

    func testObserversDeleteBeforeReturningAndRejectStaleScan() async throws {
        let replica = TestReplica()
        var journal = CookieJournal()
        let sync = replica.session {
            journal = $0; return true
        }
        replica.chromium[key] = "first"
        let initial = await withCheckedContinuation { continuation in
            sync.synchronize { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(initial)
        XCTAssertEqual(replica.mutations, [.copyToWebKit])
        replica.delay = true
        var returned: Bool?
        sync.synchronize { returned = $0 }
        XCTAssertNil(returned)
        replica.webKit[key] = "late"
        replica.chromium[key] = nil
        replica.changed?(key)
        XCTAssertTrue(journal.revoked.contains(key))
        replica.delay = false
        replica.pending?(1, [key: "first"], ([key: "first"]).mapValues { _ in "strict" }, [])
        for _ in 0..<50 where returned == nil { await Task.yield() }
        XCTAssertEqual(returned, true)
        XCTAssertEqual(replica.mutations, [.copyToWebKit, .deleteWebKit])
        replica.chromium[key] = "late"
        replica.changed?(nil)
        for _ in 0..<50 where !replica.chromium.isEmpty { await Task.yield() }
        XCTAssertTrue(replica.chromium.isEmpty)
        sync.stop()
    }

    func testPersistenceFailureAndCancellationPreventWrites() {
        for stop in [true, false] {
            let replica = TestReplica()
            replica.delay = true
            let sync = replica.session { _ in false }
            var results: [Bool] = []
            sync.synchronize { results.append($0) }
            if stop { sync.stop() }
            replica.pending?(1, [:], [:], [])
            XCTAssertEqual(results, [false])
            XCTAssertTrue(replica.invalidated)
            XCTAssertTrue(replica.mutations.isEmpty)
        }
    }
}

extension ProfileCookieSessionTests {
    func testSwitchWaitsForVerifiedReplicaAndChecksIdentityBeforeRelease() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        let profile = store.space.profileID
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        store.localProfiles.set(rules, for: profile)
        let replica = engine.replica
        replica.delay = true
        replica.chromium[key] = "initial"
        store.openTab(URL(string: "https://video.example.invalid/watch")!, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = try XCTUnwrap(store.pages[id] as? StreamingPage)
        let view = try XCTUnwrap(page.nativeView as? WKWebView)
        XCTAssertNil(view.url)
        XCTAssertFalse(view.isLoading)
        XCTAssertTrue(page.loading)
        replica.delay = false
        replica.pending?(1, replica.chromium, (replica.chromium).mapValues { _ in "strict" }, [])
        for _ in 0..<100 where view.url == nil && !view.isLoading { await Task.yield() }
        XCTAssertEqual(replica.mutations, [.copyToWebKit])
        XCTAssertEqual(replica.webKit, replica.chromium)
        XCTAssertTrue(view.isLoading || view.url != nil)
        replica.delay = true
        replica.webKit[key] = "changed"
        store.returnToChromium(id)
        XCTAssertTrue(store.pages[id] === page)
        replica.delay = false
        replica.pending?(1, replica.chromium, (replica.chromium).mapValues { _ in "strict" }, [])
        for _ in 0..<100 where store.pages[id] === page { await Task.yield() }
        XCTAssertTrue(store.pages[id] is TestPage)
        XCTAssertEqual(replica.mutations, [.copyToWebKit, .copyToChromium])
        XCTAssertEqual(replica.webKit, replica.chromium)
        store.spaceVPN.setSettings(SpaceVPNSettings(enabled: true), for: store.space.id)
        XCTAssertTrue(replica.invalidated)
    }

    func testConflictKeepsLogoutObserver() async {
        let replica = TestReplica()
        let sync = replica.session()
        replica.chromium[key] = "initial"
        replica.webKit = replica.chromium
        sync.synchronize { XCTAssertTrue($0) }
        replica.chromium[key] = "first"
        replica.webKit[key] = "second"
        sync.synchronize { XCTAssertFalse($0) }
        XCTAssertTrue(replica.mutations.isEmpty)
        replica.chromium.removeAll()
        replica.changed?(key)
        for _ in 0..<100 where !replica.webKit.isEmpty { await Task.yield() }
        XCTAssertTrue(replica.webKit.isEmpty)
        sync.stop()
    }
}

extension ProfileCookieSessionTests {
    func testPauseStatusBelongsToOneProfileAndClearsOnSettlement() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let profiles = LocalProfiles(workspace: root.appendingPathComponent("state"))
        profiles.makeStore = { _ in .nonPersistent() }
        let first = UUID(), second = UUID(), host = "video.example.invalid"
        let engine = PlaybackTestEngine()
        let replica = engine.replica
        let store = try XCTUnwrap(profiles.dataStore(first))
        let session = try XCTUnwrap(
            profiles.session(profile: first, host: host, store: store, engine: engine, allowed: { true }))
        defer { session.stop() }
        replica.chromium[key] = "first"
        replica.webKit = replica.chromium
        session.synchronize { XCTAssertTrue($0) }
        replica.chromium[key] = "left"
        replica.webKit[key] = "right"
        session.synchronize { XCTAssertFalse($0) }
        profiles.set(StreamingRules(), for: second)
        XCTAssertEqual(profiles.pausedSites(first), [host])
        XCTAssertEqual(profiles.pausedSites(second), [])
        replica.webKit = replica.chromium
        session.synchronize { XCTAssertTrue($0) }
        XCTAssertEqual(profiles.pausedSites(first), [])
    }
}

extension ProfileCookieSessionTests {
    func testShutdownCancelsPendingReturnWithoutCreatingChromiumPage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        store.localProfiles.set(rules, for: store.space.profileID)
        engine.replica.delay = true
        store.openTab(URL(string: "https://video.example.invalid/watch")!, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.pages[id] is StreamingPage)
        let created = engine.createdProfiles
        store.returnToChromium(id)
        store.shutdown()
        engine.replica.pending?(1, [:], [:], [])
        XCTAssertTrue(engine.replica.invalidated)
        XCTAssertEqual(engine.createdProfiles, created)
        XCTAssertTrue(store.pages.isEmpty)
    }
}

extension ProfileCookieSessionTests {
    func testBackgroundLookupDoesNotRecreateAGoneWebKitBinding() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("state")
        let profile = UUID()
        let third = try XCTUnwrap(BrowserEngine(rawValue: "test-driver"))
        var mapping = LocalEngineProfiles()
        _ = mapping.prepare(profile, engine: .webKit)
        _ = mapping.prepare(profile, engine: third)
        XCTAssertTrue(mapping.beginRemoval(profile, engine: .webKit))
        mapping.finishRemoval(profile, engine: .webKit)
        try mapping.write(file.appendingPathExtension("engines"))
        let profiles = LocalProfiles(workspace: file)
        XCTAssertNil(profiles.existingStore(profile))
        XCTAssertNil(profiles.webKitStoreID(profile))
    }
}
