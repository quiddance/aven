import AvenCore
import Foundation
import Testing

struct HostedAccountRequestTests {
    private struct Provider: ManagedProvider {
        let supportsHostedBilling: Bool
        var availability: ManagedServiceStatus { .inactive }
        func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
            throw ManagedError.unsupported
        }
    }

    private let origins = HostedAccountOrigins(checkout: "checkout.example", portal: "billing.example")
    private let provider = Provider(supportsHostedBilling: true)

    private func state(
        _ url: String? = nil, active: Bool? = nil, id: String = "one", head: String = "a",
        identity: String = "account", rights: Int = 7
    ) throws -> ManagedSnapshot {
        let device = ManagedDevice(id: id, rights: rights)
        return .connected(
            try ManagedMembership(
                current: device, devices: [device], revision: 2, generation: 1,
                service: active == nil ? nil : "fixture", active: active, hostedPage: url.flatMap(URL.init(string:)),
                checkpoint: ManagedCheckpoint(identity: identity, head: head)))
    }

    @Test @MainActor func summaryHasNoPaymentAuthority() throws {
        let registry = ModuleRegistry([.init(id: "summary", capabilities: [.accountStatus, .subscription])]) { _ in
            ModuleLifetime(shutdown: {})
        }
        defer { registry.close() }
        for state in [ManagedSnapshot.empty, .saved, try self.state(active: false)] {
            let account = ModuleAccount(provider: .inactive, snapshot: state, billingAvailable: true)
            registry.update(account: account, supportsShortcuts: false)
            let module = try #require(registry.active.first)
            #expect(module.intent(Data([1, 4])) == (account.status == .unverified ? .beginSubscription : nil))
            #expect(module.intent(Data([1, 2])) == nil)
            #expect(module.intent(Data([1, 3])) == nil)
        }
    }

    @Test @MainActor func setupIntervalIsOnlyASelection() throws {
        let registry = ModuleRegistry([.init(id: "summary", capabilities: [.accountStatus, .subscription])]) { _ in
            ModuleLifetime(shutdown: {})
        }
        defer { registry.close() }
        let annual = try SubscriptionOffer(months: .annual, currency: "usd", amount: 10000)
        let account = ModuleAccount(provider: .inactive, snapshot: .empty, offers: [annual])
        registry.update(account: account, supportsShortcuts: false)
        let module = try #require(registry.active.first)
        #expect(module.intent(Data([1, 4, 12])) == .beginSubscriptionFor(.annual))
        #expect(module.intent(Data([1, 4, 3])) == nil)
        #expect(module.intent(Data([1, 4, 12, 1])) == nil)
        #expect(module.intent(Data([1, 6, 12])) == nil)
        registry.update(account: ModuleAccount(provider: .inactive, snapshot: .empty), supportsShortcuts: false)
        #expect(module.intent(Data([1, 4, 12])) == nil)
        let connected = try ModuleAccount(provider: .inactive, snapshot: state(active: false), offers: [annual])
        registry.update(account: connected, supportsShortcuts: false)
        #expect(module.intent(Data([1, 4, 12])) == nil)
    }

    @Test func requestsRequireProviderAndVerifiedBillingAccess() throws {
        let inactive = try state(active: false)
        #expect(HostedAccountRequest(.checkout, origins: origins, provider: provider, snapshot: inactive) != nil)
        #expect(
            HostedAccountRequest(
                .portal, origins: origins, provider: Provider(supportsHostedBilling: false), snapshot: inactive) == nil)
        for candidate: ManagedSnapshot? in [nil, .saved, .pending, .closed, try state(rights: 5)] {
            #expect(HostedAccountRequest(.portal, origins: origins, provider: provider, snapshot: candidate) == nil)
        }
        for candidate in [try state(active: true), try state(rights: 3)] {
            #expect(HostedAccountRequest(.checkout, origins: origins, provider: provider, snapshot: candidate) == nil)
            #expect(HostedAccountRequest(.portal, origins: origins, provider: provider, snapshot: candidate) != nil)
        }
    }

    @Test func linkMustMatchTheRequestedPageAndCurrentMembership() throws {
        let inactive = try state(active: false)
        let checkout = try #require(
            HostedAccountRequest(.checkout, origins: origins, provider: provider, snapshot: inactive))
        let portal = try #require(
            HostedAccountRequest(.portal, origins: origins, provider: provider, snapshot: inactive))
        let valid = "https://checkout.example/c/pay/fixture#test"
        let billing = "https://billing.example/p/fixture"
        #expect(try checkout.destination(for: state(valid)).absoluteString == valid)
        #expect(try portal.destination(for: state(billing)).absoluteString == billing)
        #expect(throws: ManagedError.invalid) { try portal.destination(for: state(valid)) }
        for candidate in [
            try state(valid, id: "other"), try state(valid, head: "b"),
            try state(valid, identity: "another"), try state(valid, rights: 3), .empty, inactive,
        ] {
            #expect(throws: ManagedError.invalid) { try checkout.destination(for: candidate) }
        }
        for url in [
            billing, "https://checkout.example/", "https://checkout.example:8443/test",
            "https://checkout.example.other.example/s", "https://name@checkout.example/test",
            "http://checkout.example/pay", "https://checkout.example@other.example/s", "file:///test",
        ] {
            let response = try state(url)
            #expect(throws: ManagedError.invalid) { try checkout.destination(for: response) }
        }
    }

    @MainActor @Test func checkoutIntervalsRequireACurrentOfferAndBillingGrant() throws {
        let registry = ModuleRegistry([
            .init(id: "purchases", capabilities: [.accountStatus, .billing]),
            .init(id: "status", capabilities: .accountStatus),
        ]) { _ in ModuleLifetime(shutdown: {}) }
        let item = try SubscriptionOffer(months: .quarterly, currency: "usd", amount: 2540)
        let snapshot = try state(active: false)
        let account = ModuleAccount(provider: .inactive, snapshot: snapshot, billingAvailable: true, offers: [item])
        registry.update(account: account, supportsShortcuts: false)
        let purchases = try #require(registry.active.first)
        let observer = try #require(registry.active.last)
        #expect(purchases.intent(Data([1, 6, 3])) == .hostedPage(.checkoutFor(.quarterly)))
        #expect(purchases.intent(Data([1, 6, 12])) == nil)
        #expect(observer.intent(Data([1, 6, 3])) == nil)
        #expect(observer.snapshot(dark: false, account: account) == Data([2, 0, 3]))
        #expect(purchases.snapshot(dark: false, account: account)?.first == 4)
        registry.update(
            account: ModuleAccount(provider: .inactive, snapshot: snapshot, billingAvailable: true),
            supportsShortcuts: false)
        #expect(purchases.intent(Data([1, 6, 3])) == nil)
        registry.close()
    }

    @MainActor @Test func intentsRequireGrantsAndLiveActivation() throws {
        let registry = ModuleRegistry([
            .init(id: "full", capabilities: [.accountStatus, .billing]),
            .init(id: "observer", capabilities: .accountStatus),
            .init(id: "billing", capabilities: .billing),
        ]) { _ in ModuleLifetime(shutdown: {}) }
        let inactive = try ModuleAccount(provider: .inactive, snapshot: state(active: false), billingAvailable: true)
        registry.update(account: inactive, supportsShortcuts: false)
        let session = try #require(registry.active.first)
        #expect(session.intent(Data([1, 2])) == .hostedPage(.checkout))
        #expect(session.intent(Data([1, 3])) == .hostedPage(.portal))
        for data in [Data([1, 2, 1]), Data([2, 2]), Data([1, 1]), Data(), Data([1, 4])] {
            #expect(session.intent(data) == nil)
        }
        for other in registry.active.dropFirst() { #expect(other.intent(Data([1, 3])) == nil) }
        let active = try ModuleAccount(provider: .inactive, snapshot: state(active: true), billingAvailable: true)
        registry.update(account: active, supportsShortcuts: false)
        #expect(session.intent(Data([1, 2])) == nil)
        #expect(session.intent(Data([1, 3])) == .hostedPage(.portal))
        registry.update(account: .excluded, supportsShortcuts: false)
        #expect(session.intent(Data([1, 3])) == nil)
        registry.close()
    }
}
