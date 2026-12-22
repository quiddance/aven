import AvenCore
import Foundation
import Testing

@MainActor
struct ModuleRegistryTests {
    private func member(rights: Int = 7, verified: Bool = true, active: Bool? = true, hosted: URL? = nil) throws
        -> ManagedSnapshot
    {
        let current = ManagedDevice(id: "private-device", rights: rights)
        let membership = try ManagedMembership(
            current: current, devices: [current], revision: 2, generation: 1,
            service: active == nil ? nil : "private-service", active: active, hostedPage: hosted,
            currentDeviceName: "Private name",
            checkpoint: verified ? ManagedCheckpoint(identity: "private-id", head: "private-head") : nil)
        return .connected(membership)
    }

    @Test func preferencesAreScopedToAnActiveGrant() throws {
        let registry = ModuleRegistry([.init(id: "sample", capabilities: [.accountStatus, .preferences])]) { _ in
            ModuleLifetime(shutdown: {})
        }
        defer { registry.close() }
        let active = try ModuleAccount(provider: .inactive, snapshot: member())
        registry.update(account: active, supportsShortcuts: false)
        let module = try #require(registry.active.first)
        let snapshot = try #require(module.snapshot(dark: true, account: active, preferences: ["sample-key"]))
        #expect(snapshot.prefix(3) == Data([3, 1, 4]))
        #expect(try JSONDecoder().decode([String].self, from: snapshot.dropFirst(3)) == ["sample-key"])
        let change = Data([1, 5, 1]) + Data("sample-key".utf8)
        #expect(module.intent(change) == .preference("sample-key", true))
        #expect(module.intent(Data([1, 5, 2, 97])) == nil)
        #expect(module.intent(Data([1, 5, 0, 46])) == nil)
        #expect(module.intent(Data([1, 5, 0]) + Data(repeating: 97, count: 65)) == nil)
        registry.update(
            account: try ModuleAccount(provider: .inactive, snapshot: member(active: false)), supportsShortcuts: false)
        #expect(module.intent(change) == nil)
    }

    @Test func activationIsOrderedAndScoped() throws {
        var events: [String] = []
        var statuses: [ModuleAccount.Status] = []
        let registry = ModuleRegistry([
            .init(id: "panel", requires: ["billing"], capabilities: [.openShortcuts]),
            .init(id: "billing", requires: ["identity"], capabilities: [.billing]),
            .init(id: "identity", capabilities: [.accountStatus]),
            .init(id: "independent"),
        ]) { id in
            events.append("start " + id)
            return ModuleLifetime(
                accountChanged: { statuses.append($0) },
                shutdown: { events.append("stop " + id) })
        }
        #expect(events.isEmpty)
        let verified = try ModuleAccount(provider: .inactive, snapshot: member(), billingAvailable: true)
        registry.update(account: verified, supportsShortcuts: true)
        let original = registry.active
        #expect(original.map(\.id) == ["identity", "billing", "panel", "independent"])
        let panel = try #require(original.first { $0.id == "panel" })
        let identity = try #require(original.first)
        #expect(identity.snapshot(dark: true, account: verified) == Data([2, 1, 4]))
        #expect(panel.snapshot(dark: false, account: verified) == Data([1, 0]))
        #expect(identity.intent(Data([1, 1])) == nil)
        #expect(panel.intent(Data([1, 1])) == .openShortcuts)
        #expect(panel.intent(Data([1, 1, 0])) == nil)
        #expect(panel.intent(Data([2, 1])) == nil)
        let detached = try #require(panel.attach { events.append("already detached") })
        panel.detach(detached)
        _ = panel.attach { events.append("close surface") }
        registry.update(account: verified, supportsShortcuts: true)
        #expect(events.count == 4)
        #expect(statuses == [.entitled])
        let reduced = try ModuleAccount(
            provider: .inactive, snapshot: member(rights: 5, active: false), billingAvailable: true)
        registry.update(account: reduced, supportsShortcuts: true)
        #expect(events.suffix(3) == ["close surface", "stop panel", "stop billing"])
        #expect(identity === registry.active.first)
        #expect(statuses == [.entitled, .needsSubscription])
        #expect(identity.snapshot(dark: false, account: reduced) == Data([2, 0, 3]))
        #expect(panel.intent(Data([1, 1])) == nil)
        #expect(panel.attach {} == nil)
        #expect(panel.snapshot(dark: true, account: verified) == nil)
        #expect(registry.blocked["billing"] == .missingCapability)
        #expect(registry.blocked["panel"] == .dependency("billing"))
        registry.update(account: verified, supportsShortcuts: true)
        #expect(registry.active.first { $0.id == "panel" } !== panel)
        registry.close()
        registry.close()
        #expect(events.suffix(4) == ["stop independent", "stop panel", "stop billing", "stop identity"])
        #expect(registry.active.isEmpty)
    }

    @Test func brokenModulesDoNotDisableIndependentOnes() {
        var started: [String] = []
        let registry = ModuleRegistry([
            .init(id: "duplicate"), .init(id: "duplicate"), .init(id: "bad id"),
            .init(id: "missing", requires: ["absent"]), .init(id: "child", requires: ["missing"]),
            .init(id: "cycle-a", requires: ["cycle-b"]), .init(id: "cycle-b", requires: ["cycle-a"]),
            .init(id: "unknown", capabilities: .init(rawValue: 128)),
            .init(id: "navigation", capabilities: .openShortcuts),
            .init(id: "account", capabilities: .accountStatus),
            .init(id: "failure"), .init(id: "blocked", requires: ["failure"]),
            .init(id: "working"),
        ]) { id in
            started.append(id)
            if id == "failure" { return nil }
            return ModuleLifetime(shutdown: {})
        }
        registry.update(account: .excluded, supportsShortcuts: false)
        #expect(started == ["failure", "working"])
        #expect(registry.active.map(\.id) == ["working"])
        for id in ["navigation", "account", "unknown"] { #expect(registry.blocked[id] == .missingCapability) }
        #expect(registry.blocked["duplicate"] == .invalidRegistration)
        #expect(registry.blocked["bad id"] == .invalidRegistration)
        #expect(registry.blocked["missing"] == .dependency("absent"))
        #expect(registry.blocked["child"] == .dependency("missing"))
        #expect(registry.blocked["cycle-b"] == .cycle)
        #expect(registry.blocked["blocked"] == .dependency("failure"))
        #expect(registry.blocked["failure"] == .startFailed)
        registry.close()
    }

    @Test func billingRequiresCurrentVerifiedMembership() throws {
        let hosted = try member(active: nil, hosted: URL(string: "https://example.com/"))
        for snapshot: ManagedSnapshot? in [
            nil, .empty, .saved, .pending, .pendingRecovery, .recoveryRequired,
            try member(verified: false), hosted,
        ] {
            let projection = ModuleAccount(provider: .inactive, snapshot: snapshot, billingAvailable: true)
            #expect(projection.status == .unverified)
            #expect(!projection.canManageBilling)
        }
        for provider: ManagedServiceStatus in [.excluded, .disabled, .unavailable] {
            let projection = try ModuleAccount(provider: provider, snapshot: member(), billingAvailable: true)
            #expect(projection == .excluded)
        }
        let billing = try ModuleAccount(
            provider: .inactive, snapshot: member(rights: 3, active: nil), billingAvailable: true)
        #expect(billing.canManageBilling)
        #expect(billing.status == .connected)
        #expect(ModuleAccount(provider: .inactive, snapshot: .closed).status == .closed)
    }
}
