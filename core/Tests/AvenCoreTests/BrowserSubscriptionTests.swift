import AvenCore
import Foundation
import Observation
import Testing

@MainActor
struct BrowserSubscriptionTests {
    private actor Provider: ManagedProvider {
        nonisolated let availability: ManagedServiceStatus
        let local: ManagedSnapshot
        var response: ManagedSnapshot?
        private(set) var inspections = 0
        private(set) var checks = 0
        private(set) var waiting = false
        private var resume: CheckedContinuation<Void, Never>?
        private let suspended: Bool

        init(
            _ response: ManagedSnapshot, local: ManagedSnapshot = .saved, suspended: Bool = false,
            availability: ManagedServiceStatus = .inactive
        ) {
            self.response = response
            self.local = local
            self.suspended = suspended
            self.availability = availability
        }

        func perform(_ operation: ManagedOperation) throws -> ManagedSnapshot {
            guard case .inspect = operation else {
                Issue.record("A status request must never replay a change")
                throw ManagedError.invalid
            }
            inspections += 1
            return local
        }

        func subscriptionOverview() async throws -> ManagedSnapshot {
            checks += 1
            if suspended {
                waiting = true
                await withCheckedContinuation { resume = $0 }
            }
            guard let response else { throw ManagedError.unavailable }
            return response
        }

        func respond(with snapshot: ManagedSnapshot?) {
            response = snapshot
        }

        func release() {
            waiting = false
            resume?.resume()
            resume = nil
        }
    }

    private func member(_ active: Bool?, verified: Bool = true, rights: Int = 7) throws -> ManagedSnapshot {
        let device = ManagedDevice(id: "device", rights: rights)
        return .connected(
            try ManagedMembership(
                current: device, devices: [device], revision: 1, generation: 1,
                service: active == nil ? nil : "fixture", active: active,
                checkpoint: verified ? ManagedCheckpoint(identity: "id", head: "head") : nil))
    }

    @Test func serviceRequiresCurrentConsentAndSerializesLateReplies() async throws {
        var allowed = Set<String>()
        var pending: CheckedContinuation<Void, Never>?
        var started = 0
        var accepted = 0
        var binding = "first"
        let service = BrowserSync(enabled: { allowed.contains($0) }) { permit in
            #expect(permit.isCurrent)
            #expect(permit.scope == binding && permit.revision == 1)
            started += 1
            if started == 1 { await withCheckedContinuation { pending = $0 } }
            if permit.isCurrent { accepted += 1 }
        }
        let provider = try Provider(member(true))
        let indicator = BrowserSubscription(provider: provider, sync: service, scope: { _ in binding })
        await indicator.refresh()
        await Task.yield()
        #expect(started == 0)
        allowed.insert(binding)
        service.preferenceChanged()
        service.preferenceChanged()
        for _ in 0..<100 where pending == nil { await Task.yield() }
        #expect(started == 1)
        allowed.removeAll()
        service.preferenceChanged()
        allowed.insert(binding)
        service.preferenceChanged()
        await Task.yield()
        #expect(started == 1)
        pending?.resume()
        for _ in 0..<100 where accepted == 0 { await Task.yield() }
        #expect(started == 2 && accepted == 1)
        binding = "other"
        await indicator.refresh()
        service.preferenceChanged()
        await Task.yield()
        #expect(started == 2)
        await provider.respond(with: try member(false))
        await indicator.refresh()
        allowed.insert(binding)
        service.preferenceChanged()
        await Task.yield()
        #expect(started == 2)
        await provider.respond(with: try member(true))
        await indicator.refresh()
        for _ in 0..<100 where accepted == 1 { await Task.yield() }
        #expect(accepted == 2)
        indicator.shutdown()
        service.preferenceChanged()
        await Task.yield()
        #expect(started == 3)
    }

    @Test func unavailableBuildAndReadingNeverInitiateWork() async throws {
        for availability in [ManagedServiceStatus.excluded, .disabled, .unavailable] {
            let provider = try Provider(member(true), availability: availability)
            let indicator = BrowserSubscription(provider: provider)
            indicator.startMonitoring()
            await indicator.refresh()
            #expect(indicator.status == .excluded)
            #expect(await provider.inspections == 0)
        }
        let provider = try Provider(member(true), local: .empty)
        let indicator = BrowserSubscription(provider: provider)
        #expect(indicator.status == .unknown)
        #expect(await provider.inspections == 0)
        await indicator.refresh()
        #expect(indicator.status == .signedOut)
        #expect(await provider.checks == 0)
    }

    @Test func onlyFreshVerifiedDecisionsReachBrowserServices() async throws {
        var updates: [ModuleAccount.Status] = []
        var stopped = false
        let registry = ModuleRegistry([
            .init(id: "observer", capabilities: [.browserService, .accountStatus]),
            .init(id: "checkout", capabilities: [.browserService, .billing]),
            .init(id: "setup", capabilities: [.browserService, .subscription]),
        ]) { id in
            #expect(id == "observer")
            return ModuleLifetime(accountChanged: { updates.append($0) }, shutdown: { stopped = true })
        }
        let provider = try Provider(member(true))
        let indicator = BrowserSubscription(provider: provider, modules: registry)
        #expect(updates == [.unverified])
        #expect(registry.active.count == 1)
        let changed = expectationForChange(indicator)
        await indicator.refresh()
        #expect(await changed.value == true)
        #expect(indicator.status.isSubscribed)
        #expect(updates == [.unverified, .entitled])
        let old = indicator.beginCheck()
        #expect(!indicator.status.isSubscribed)
        let current = indicator.beginCheck()
        indicator.finishCheck(current, snapshot: try member(false))
        indicator.finishCheck(old, snapshot: try member(true))
        #expect(indicator.status == .inactive)
        #expect(updates.last == .needsSubscription)
        for invalid: ManagedSnapshot? in [
            nil, .saved, .pending, .recoveryRequired, try member(true, verified: false),
            try member(nil, rights: 3),
        ] {
            indicator.finishCheck(indicator.beginCheck(), snapshot: invalid)
            #expect(indicator.status == .unavailable)
            #expect(updates.last == .unverified)
        }
        indicator.shutdown()
        #expect(stopped && registry.active.isEmpty)
        #expect(indicator.status == .excluded)
    }

    private func expectationForChange(_ indicator: BrowserSubscription) -> Task<Bool, Never> {
        let (stream, sink) = AsyncStream<Bool>.makeStream()
        withObservationTracking {
            _ = indicator.status
        } onChange: {
            sink.yield(true)
        }
        return Task {
            sink.finish()
            var iterator = stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }
    }

    @Test func concurrentActionsShareWorkAndLoseToNewerAccountResult() async throws {
        let provider = try Provider(member(true), suspended: true)
        let indicator = BrowserSubscription(provider: provider)
        let first = Task { await indicator.refresh() }
        let second = Task { await indicator.refresh() }
        for _ in 0..<200 where !(await provider.waiting) { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await provider.waiting)
        #expect(indicator.status == .checking)
        #expect(await provider.inspections == 1)
        indicator.finishCheck(indicator.beginCheck(), snapshot: .closed)
        await provider.release()
        await first.value
        await second.value
        #expect(indicator.status == .signedOut)
        #expect(await provider.checks == 1)
    }

    private func waitForStatus(_ status: SubscriptionStatus, in indicator: BrowserSubscription) async throws {
        for _ in 0..<500 where indicator.status != status {
            try await Task.sleep(for: .milliseconds(4))
        }
        #expect(indicator.status == status)
    }

    @Test func managedBrowserChecksAtStartupAndEveryTwoHoursWithoutSettings() async throws {
        #expect(BrowserSubscription.refreshInterval == .seconds(7200))
        let provider = try Provider(member(true))
        let indicator = BrowserSubscription(provider: provider, lifetime: .milliseconds(80))
        defer { indicator.shutdown() }
        indicator.startMonitoring()
        indicator.startMonitoring()
        try await waitForStatus(.active, in: indicator)
        #expect(await provider.checks == 1)
        await provider.respond(with: try member(false))
        try await waitForStatus(.inactive, in: indicator)
        await provider.respond(with: nil)
        try await waitForStatus(.unavailable, in: indicator)
        #expect(!indicator.status.isSubscribed)
        await provider.respond(with: try member(true))
        try await waitForStatus(.active, in: indicator)
        #expect(await provider.checks >= 4)
    }

    @Test func automaticChecksStayLocalWithoutAnAccountAndStopAtShutdown() async throws {
        let provider = try Provider(member(true), local: .empty)
        let indicator = BrowserSubscription(provider: provider, lifetime: .milliseconds(60))
        indicator.startMonitoring()
        try await waitForStatus(.signedOut, in: indicator)
        #expect(await provider.checks == 0)
        indicator.shutdown()
        let count = await provider.inspections
        try await Task.sleep(for: .milliseconds(120))
        #expect(await provider.inspections == count)
        #expect(indicator.status == .excluded)
    }

    @Test func accountActionSupersedesStartupAndRestartsTheTimer() async throws {
        let provider = try Provider(member(true), suspended: true)
        let indicator = BrowserSubscription(provider: provider, lifetime: .milliseconds(80))
        indicator.startMonitoring()
        try await waitForStatus(.checking, in: indicator)
        for _ in 0..<200 where !(await provider.waiting) { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await provider.waiting)
        let token = indicator.beginCheck()
        indicator.finishCheck(token, snapshot: try member(false))
        await provider.release()
        try await Task.sleep(for: .milliseconds(15))
        #expect(indicator.status == .inactive)
        for _ in 0..<200 where !(await provider.waiting) { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await provider.checks == 2)
        indicator.shutdown()
        await provider.release()
        await Task.yield()
        #expect(indicator.status == .excluded)
    }

    @Test func expiresWithoutPolling() async throws {
        let provider = try Provider(member(true))
        let indicator = BrowserSubscription(provider: provider, lifetime: .milliseconds(50))
        await indicator.refresh()
        #expect(indicator.status.isSubscribed)
        try await Task.sleep(for: .milliseconds(90))
        #expect(indicator.status == .unknown)
        #expect(await provider.checks == 1)
    }
}
