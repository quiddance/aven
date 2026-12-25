import Foundation

/// A replica is local to an Aven profile and a native store. It is never a workspace ID.
package struct ProfileReplica: Hashable, Sendable {
    package let profile: UUID
    package let engine: BrowserEngine
    package let store: UUID

    package init(profile: UUID, engine: BrowserEngine, store: UUID) {
        self.profile = profile
        self.engine = engine
        self.store = store
    }
}

/// One trusted endpoint per engine and exact host. Adapters retain native payloads
/// only for the current scan and reject transfers outside their local authority.
@MainActor
package protocol ProfileEngineAdapter: AnyObject {
    var replica: ProfileReplica { get }
    var host: String { get }
    func scan(_ reply: @escaping (ProfileCookieSnapshot?) -> Void)
    func apply(
        key: String, revision: UInt, source: ProfileEngineAdapter?, sourceRevision: UInt,
        reply: @escaping (Bool) -> Void)
    func discardSnapshot()
    func invalidate()
}

/// One owner per logical Aven profile. Tabs in all windows share the same host sessions.
@MainActor
package final class AvenProfileCoordinator {
    package let id: UUID
    package private(set) var replicas: [BrowserEngine: ProfileReplica] = [:]
    private var sessions: [String: ProfileCookieSession] = [:]

    package init(id: UUID) { self.id = id }

    @discardableResult
    package func register(_ replica: ProfileReplica) -> Bool {
        guard replica.profile == id else { return false }
        if let existing = replicas[replica.engine] { return existing == replica }
        guard !replicas.values.contains(where: { $0.store == replica.store }) else { return false }
        stop()
        replicas[replica.engine] = replica
        return true
    }

    package func session(
        host: String, journal: CookieJournal, allowed: @escaping () -> Bool,
        persist: @escaping (CookieJournal) -> Bool, status: @escaping (Bool) -> Void,
        connect: ProfileCookieSession.Connect
    ) -> ProfileCookieSession? {
        guard !replicas.isEmpty, allowed(), ProfileSite.parse(host) == host,
            journal.engines.isSubset(of: replicas.keys)
        else { return nil }
        if let active = sessions[host], !active.stopped { return active }
        let session = ProfileCookieSession(
            replicas: replicas, host: host, journal: journal, allowed: allowed, persist: persist, status: status)
        sessions[host] = session
        session.start(connect)
        return session
    }

    package func stop(where matches: (String) -> Bool = { _ in true }) {
        for (host, session) in sessions where matches(host) {
            sessions[host] = nil
            session.stop()
        }
    }
}

/// Batches complete snapshots before a decision. Missing adapters are failures, never logouts.
@MainActor
package final class ProfileCookieSession {
    package typealias Completion = (Bool) -> Void
    package typealias Connect = (
        @escaping (BrowserEngine, String?) -> Void, @escaping ([ProfileEngineAdapter]) -> Void
    ) -> Void

    private let replicas: [BrowserEngine: ProfileReplica]
    private let host: String
    private var coordinator: ProfileCookieCoordinator
    private let persist: (CookieJournal) -> Bool
    private let allowed: () -> Bool
    private let status: (Bool) -> Void
    private var adapters: [BrowserEngine: ProfileEngineAdapter] = [:]
    private var waiting: [Completion] = []
    private var deadline: Task<Void, Never>?
    private var dirty = false
    private var running = false
    private var resume = false
    private var attempts = 0
    private var generation = 0
    private var snapshots: [BrowserEngine: ProfileCookieSnapshot] = [:]
    package private(set) var stopped = false

    /// Describes only the last completed scan. Even agreement does not prove authentication.
    package enum Coverage { case empty, excluded, partial, matched }
    package private(set) var coverage: Coverage?

    fileprivate init(
        replicas: [BrowserEngine: ProfileReplica], host: String, journal: CookieJournal,
        allowed: @escaping () -> Bool, persist: @escaping (CookieJournal) -> Bool,
        status: @escaping (Bool) -> Void
    ) {
        self.replicas = replicas
        self.host = host
        coordinator = ProfileCookieCoordinator(journal)
        self.allowed = allowed
        self.persist = persist
        self.status = status
    }

    fileprivate func start(_ connect: Connect) {
        watchDeadline()
        connect({ [weak self] engine, key in self?.changed(engine, key) }) { [weak self] endpoints in
            guard let self, !stopped, adapters.isEmpty, allowed(),
                endpoints.count == replicas.count, Set(endpoints.map { $0.replica.engine }).count == replicas.count,
                endpoints.allSatisfy({ $0.host == self.host && self.replicas[$0.replica.engine] == $0.replica })
            else {
                endpoints.forEach { $0.invalidate() }
                self?.fail()
                return
            }
            for endpoint in endpoints { adapters[endpoint.replica.engine] = endpoint }
            drain()
        }
    }

    package func synchronize(allowNewSignIn: Bool = false, completion: @escaping Completion) {
        guard !stopped else { completion(false); return }
        waiting.append(completion)
        resume = resume || allowNewSignIn
        dirty = true
        drain()
    }

    package func stop() {
        guard !stopped else { return }
        stopped = true
        for adapter in adapters.values { adapter.invalidate() }
        adapters.removeAll()
        finish(false)
    }

    private func changed(_ engine: BrowserEngine, _ deleted: String?) {
        guard !stopped, replicas[engine] != nil else { return }
        if let deleted {
            coordinator.deleted(deleted, by: engine)
            guard persist(coordinator.journal) else { fail(); return }
        }
        dirty = true
        Task { @MainActor [weak self] in self?.drain() }
    }

    private func drain() {
        guard !stopped, !running, dirty, !adapters.isEmpty else { return }
        guard allowed(), attempts < 256 * adapters.count else { fail(); return }
        running = true
        dirty = false
        attempts += 1
        generation += 1
        let scan = generation
        watchDeadline()
        for (engine, adapter) in adapters {
            guard !stopped, generation == scan else { return }
            adapter.scan { [weak self] row in
                guard let self, !stopped, generation == scan, snapshots[engine] == nil else { return }
                guard let row else {
                    if dirty { retry() } else { fail() }
                    return
                }
                snapshots[engine] = row
                if snapshots.count == adapters.count { decide() }
            }
        }
    }

    private func decide() {
        if dirty { retry(); return }
        guard allowed() else { fail(); return }
        let step = coordinator.reconcile(snapshots, allowNewSignIn: resume)
        guard persist(coordinator.journal) else { fail(); return }
        switch step {
        case .settled: finish(true)
        case .conflict: finish(false)
        case .copy(let key, let source, let target): apply(key, to: target, from: source)
        case .delete(let key, let target): apply(key, to: target, from: nil)
        }
    }

    private func apply(_ key: String, to target: BrowserEngine, from origin: BrowserEngine?) {
        guard allowed(), let adapter = adapters[target], let revision = snapshots[target]?.revision
        else { fail(); return }
        let scan = generation
        adapter.apply(
            key: key, revision: revision, source: origin.flatMap { adapters[$0] },
            sourceRevision: origin.flatMap { snapshots[$0]?.revision } ?? 0
        ) { [weak self] success in
            guard let self, !stopped, generation == scan else { return }
            guard success || dirty else { fail(); return }
            retry()
        }
    }

    private func discard() {
        generation += 1
        snapshots.removeAll()
        for adapter in adapters.values { adapter.discardSnapshot() }
        running = false
    }

    private func retry() {
        discard()
        dirty = true
        Task { @MainActor [weak self] in self?.drain() }
    }

    private func watchDeadline() {
        guard deadline == nil else { return }
        deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.fail()
        }
    }

    private func fail() {
        guard !stopped else { return }
        status(false)
        stop()
    }

    private func finish(_ success: Bool) {
        if success {
            let excluded = snapshots.values.contains { !$0.excluded.isEmpty }
            let shared = !coordinator.journal.linked.isSubset(of: coordinator.journal.revoked)
            coverage = shared ? (excluded ? .partial : .matched) : (excluded ? .excluded : .empty)
        } else {
            coverage = nil
        }
        deadline?.cancel()
        deadline = nil
        discard()
        attempts = 0
        resume = false
        let requests = waiting
        waiting.removeAll()
        if !stopped { status(success) }
        for request in requests { request(success) }
    }
}
