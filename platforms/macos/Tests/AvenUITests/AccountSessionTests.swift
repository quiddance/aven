#if DEBUG
    import AvenCore
    import Foundation
    import Testing
    @testable import AvenUI

    @MainActor
    struct AccountSessionTests {
        private struct SavedProvider: ManagedProvider {
            var availability: ManagedServiceStatus { .inactive }
            func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
                guard case .inspect = operation else {
                    Issue.record("Unexpected automatic operation"); throw ManagedError.invalid
                }
                return .saved
            }
            func subscriptionOverview() async throws -> ManagedSnapshot { .pending }
        }

        #if !AVEN_MODULES
            @Test func independentIdentityHasNoBrowserSubscription() async {
                let source = SavedProvider()
                #expect(configuredIdentity(source) is SavedProvider)
                let subscription = BrowserModules.makeSubscription(provider: source, monitor: true)
                await subscription.refresh()
                #expect(subscription.status == .excluded)
            }
        #endif

        @Test func subscriptionEntryNeverReplaysPendingChanges() async throws {
            for enabled in [true, false] {
                let session = AccountSession(provider: SavedProvider(), isCurrent: { true })
                session.openPane(subscription: enabled)
                try await wait { session.activity == nil }
                switch (enabled, session.snapshot) {
                case (true, .pending), (false, .saved): break
                default: Issue.record("Unexpected account entry state")
                }
            }
        }

        private let restricted = AccountPolicy(
            origins: HostedAccountOrigins(checkout: "checkout.example", portal: "billing.example"),
            allowsDevices: { $0 == .entitled })

        @Test func identityOnlyAllowsVerifiedDevicesWithoutBilling() async throws {
            let provider = Provider()
            let session = AccountSession(provider: provider, policy: .identity, isCurrent: { true })
            #expect(!session.deviceAccess)
            session.run(.refresh)
            try await wait { session.activity == nil }
            #expect(session.deviceAccess)
            #expect(!session.account.canManageBilling)
            session.request(.checkout)
            #expect(session.activity == nil)
            #expect(await provider.requests == 0)
            session.showDevices()
            #expect(session.managingDevices)
            session.close()
            #expect(!session.deviceAccess && !session.managingDevices)
        }

        private actor Provider: ManagedProvider {
            nonisolated var availability: ManagedServiceStatus { .inactive }
            nonisolated var supportsHostedBilling: Bool { true }
            private var completion: CheckedContinuation<ManagedSnapshot, Never>?
            private(set) var requests = 0
            private var active = false
            private(set) var checks = 0
            private var identity = "account"
            func replaceIdentity() { identity = "different" }
            func subscriptionOverview() throws -> ManagedSnapshot {
                checks += 1
                return try response()
            }
            func setActive(_ value: Bool) { active = value }

            func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
                switch operation {
                case .refresh: return try response()
                case .checkout:
                    requests += 1
                    return await withCheckedContinuation { completion = $0 }
                default: throw ManagedError.unsupported
                }
            }

            func reply() throws {
                let url = URL(string: "https://checkout.example/fixture")!
                completion?.resume(returning: try response(link: url))
                completion = nil
            }

            private func response(link: URL? = nil) throws -> ManagedSnapshot {
                let device = ManagedDevice(id: "test", rights: 7)
                return .connected(
                    try ManagedMembership(
                        current: device, devices: [device], revision: 1, generation: 1,
                        service: link == nil ? "fixture" : nil, active: link == nil ? active : nil,
                        hostedPage: link, checkpoint: ManagedCheckpoint(identity: identity, head: "head")))
            }
        }

        private func wait(until ready: () async -> Bool) async throws {
            for _ in 0..<200 {
                if await ready() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            Issue.record("The expected provider transition did not occur")
        }

        @Test func onlyOneRequestCanStartAndItsResultDoesNotGrantAccess() async throws {
            let provider = Provider()
            var opened = 0
            let session = AccountSession(
                provider: provider, policy: restricted,
                open: { _ in
                    opened += 1; return true
                }, isCurrent: { true })
            session.request(.checkout)
            session.run(.checkout)
            #expect(session.activity == nil)
            session.run(.refresh)
            try await wait { session.account.canManageBilling }
            session.request(.checkout)
            session.request(.checkout)
            try await wait { await provider.requests == 1 }
            #expect(!session.account.canManageBilling)
            try await provider.reply()
            try await wait { session.activity == nil }
            #expect(opened == 0)
            #expect(session.checkout?.url.host == "checkout.example")
            #expect(!session.deviceAccess && !session.canPair)
            session.finishCheckout(inBrowser: true)
            session.finishCheckout(inBrowser: true)
            #expect(opened == 1)
            #expect(session.snapshot == nil)
            #expect(session.notice == .awaitingPayment)
            #expect(await provider.requests == 1)
        }

        @Test func closingAccountPaneDropsMembershipButKeepsOnlyTheBrowserStatus() async throws {
            let provider = Provider()
            await provider.setActive(true)
            let subscription = BrowserSubscription(provider: provider)
            let session = AccountSession(
                provider: provider, policy: restricted, subscription: subscription, isCurrent: { true })
            session.run(.refresh)
            try await wait { session.activity == nil }
            session.close()
            #expect(session.snapshot == nil)
            #expect(subscription.status.isSubscribed)
            await provider.setActive(false)
            session.run(.refresh)
            #expect(!subscription.status.isSubscribed)
            try await wait { session.activity == nil }
            #expect(subscription.status == .inactive)
            session.request(.checkout)
            try await wait { await provider.requests == 1 }
            session.close()
            try await provider.reply()
            #expect(subscription.status == .unavailable)
        }

        @Test func managementRequiresFreshEntitlementAfterCheckout() async throws {
            let provider = Provider()
            let session = AccountSession(
                provider: provider, policy: restricted,
                open: { _ in
                    Issue.record("Unexpected external link"); return false
                }, isCurrent: { true })
            session.run(.refresh)
            try await wait { session.activity == nil }
            guard case .connected(let member) = session.snapshot else { Issue.record("Missing account"); return }
            #expect(!session.deviceAccess)
            session.showDevices()
            #expect(!session.managingDevices)
            session.run(.renameCurrentDevice(member, name: "Desk"))
            session.run(.manage(member, .permissions(member.current, rights: 1)))
            session.run(.manage(member, .remove(member.current)))
            #expect(session.activity == nil && session.snapshot != nil)
            session.request(.checkout)
            try await wait { await provider.requests == 1 }
            try await provider.reply()
            try await wait { session.checkout != nil }
            session.run(.refresh)
            #expect(session.activity == nil && !session.deviceAccess)
            session.finishCheckout()
            try await wait { session.activity == nil }
            #expect(!session.deviceAccess)
            await provider.setActive(true)
            session.run(.refresh)
            try await wait { session.deviceAccess }
            session.request(.checkout)
            #expect(session.activity == nil)
            session.showDevices()
            #expect(session.managingDevices)
            await provider.setActive(false)
            session.run(.refresh)
            #expect(!session.deviceAccess)
            try await wait { session.activity == nil }
            #expect(!session.deviceAccess && !session.managingDevices)
        }

        @Test func paymentConfirmationUpdatesThePaneAndBrowserWithoutAnotherClick() async throws {
            for mode in ["sheet", "external", "dismissed", "manual"] {
                let provider = Provider()
                let subscription = BrowserSubscription(provider: provider)
                let session = AccountSession(
                    provider: provider, policy: restricted, subscription: subscription,
                    confirmationDelays: Array(repeating: .milliseconds(15), count: 20),
                    open: { _ in true }, isCurrent: { true })
                session.run(.refresh)
                try await wait { session.activity == nil }
                session.request(.checkout)
                try await wait { await provider.requests == 1 }
                try await provider.reply()
                try await wait { session.checkout != nil }
                if mode != "sheet" { session.finishCheckout(inBrowser: mode != "dismissed") }
                if mode == "manual" { session.run(.refresh) }
                try await wait { await provider.checks > 0 }
                #expect(!session.deviceAccess && !subscription.status.isSubscribed)
                await provider.setActive(true)
                try await wait { session.deviceAccess }
                #expect(session.checkout == nil && session.notice == nil)
                #expect(subscription.status.isSubscribed)
                #expect(await provider.requests == 1)
                session.close()
            }
        }

        @Test func confirmationStopsOnCloseOrChangedAccountAndExpires() async throws {
            for mode in ["closed", "changed", "timeout"] {
                let provider = Provider()
                let session = AccountSession(
                    provider: provider, policy: restricted, confirmationDelays: [.milliseconds(25), .milliseconds(25)],
                    open: { _ in true }, isCurrent: { true })
                session.run(.refresh)
                try await wait { session.activity == nil }
                session.request(.checkout)
                try await wait { await provider.requests == 1 }
                try await provider.reply()
                try await wait { session.checkout != nil }
                session.finishCheckout(inBrowser: true)
                if mode == "closed" { session.close() }
                if mode == "changed" { await provider.replaceIdentity() }
                if mode != "timeout" { await provider.setActive(true) }
                try await Task.sleep(for: .milliseconds(120))
                #expect(!session.deviceAccess && session.checkout == nil)
                #expect(await provider.checks == (mode == "closed" ? 0 : mode == "changed" ? 1 : 2))
                if mode != "closed" { #expect(session.notice == .browser) }
            }
        }

        @Test func lateLinkCannotEscapeCancellationOrLossOfAccess() async throws {
            for close in [true, false] {
                let provider = Provider()
                var opened = false
                var current = true
                let session = AccountSession(
                    provider: provider, policy: restricted,
                    open: { _ in
                        opened = true; return true
                    },
                    isCurrent: { current })
                session.run(.refresh)
                try await wait { session.account.canManageBilling }
                session.request(.checkout)
                try await wait { await provider.requests == 1 }
                if close { session.close() } else { current = false }
                try await provider.reply()
                try await wait { session.activity == nil }
                await Task.yield()
                #expect(!opened)
                #expect(session.checkout == nil)
                #expect(session.snapshot == nil)
                #expect(session.notice == nil)
            }
        }
    }
#endif
