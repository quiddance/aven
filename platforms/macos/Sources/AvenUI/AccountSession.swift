#if DEBUG
    import AppKit
    import AvenCore
    import Observation

    /// Each mounted Account pane owns exactly one session. Membership is never persisted here.
    @MainActor
    @Observable
    final class AccountSession {
        enum Notice: String, Encodable {
            case canceledInspect, canceledKit, canceledLink, canceledRefresh, stopped, browser, awaitingPayment
            case nameCleared, nameSaved, created, replaced, recovered, accessUpdated, inspectFailed
            case renameFailed, kitFailed, pageFailed, storage, conflict, refused, refreshFailed, changeFailed
        }

        enum Activity: String, Encodable {
            case inspect, refresh, create, verifyKit, recover, replaceKit, rename, permissions, closing, hosted

            init(_ operation: ManagedOperation) {
                switch operation {
                case .inspect: self = .inspect
                case .refresh: self = .refresh
                case .activateAndSave: self = .create
                case .checkKit, .previewRecovery: self = .verifyKit
                case .confirmRecovery, .resumeRecovery: self = .recover
                case .renameCurrentDevice: self = .rename
                case .manage(_, .close): self = .closing
                case .manage: self = .permissions
                case .replaceKit: self = .replaceKit
                case .checkout, .checkoutFor, .portal: self = .hosted
                }
            }

            var cancellation: Notice {
                switch self {
                case .inspect: .canceledInspect
                case .verifyKit: .canceledKit
                case .hosted: .canceledLink
                case .refresh: .canceledRefresh
                default: .stopped
                }
            }
        }

        private(set) var presentationID = UUID()
        func canAccept(_ epoch: UUID) -> Bool { isCurrent() && epoch == presentationID }

        let provider: any ManagedProvider
        private let isCurrent: () -> Bool
        private let open: (URL) -> Bool
        struct Checkout: Identifiable {
            let id = UUID()
            let url: URL
        }
        @ObservationIgnored private var pendingCheckout: HostedAccountRequest?
        @ObservationIgnored private var confirmationTask: Task<Void, Never>?
        private let confirmationDelays: [Duration]
        private(set) var checkout: Checkout?
        private(set) var pairing: DevicePairing?

        private let policy: AccountPolicy
        func preferencesChanged() {
            subscription?.sync?.preferenceChanged()
        }

        private let subscription: BrowserSubscription?
        @ObservationIgnored private var subscriptionCheck: UInt64?
        var deviceAccess: Bool {
            guard let status = account.status, status != .unverified, status != .closed else { return false }
            return policy.allowsDevices(status)
        }
        private(set) var managingDevices = false

        func showDevices() {
            guard isCurrent(), deviceAccess, pairing == nil, checkout == nil, task == nil else { return }
            presentationID = UUID()
            managingDevices = true
        }

        func dismissDevices() {
            guard managingDevices else { return }
            presentationID = UUID()
            managingDevices = false
            pairing?.interrupt()
            pairing = nil
        }

        func finishCheckout(inBrowser: Bool = false) {
            guard let checkout, isCurrent() else { return }
            self.checkout = nil
            if inBrowser {
                if open(checkout.url) {
                    notice = .awaitingPayment
                    watchCheckout()
                } else {
                    stopWatchingCheckout()
                    notice = .pageFailed
                }
            } else {
                run(.refresh)
            }
        }

        private func stopWatchingCheckout() {
            confirmationTask?.cancel()
            confirmationTask = nil
            pendingCheckout = nil
        }

        // The status-only operation never resumes a pending signed account change.
        // Keep the current sheet and focus intact until the provider confirms access.
        private func watchCheckout() {
            guard let request = pendingCheckout else { return }
            confirmationTask?.cancel()
            let epoch = presentationID
            let generation = subscription?.generation
            confirmationTask = Task { [weak self, provider, confirmationDelays] in
                defer {
                    if !Task.isCancelled, let self, self.canAccept(epoch) {
                        self.pendingCheckout = nil
                        self.confirmationTask = nil
                        if self.notice == .awaitingPayment { self.notice = .browser }
                    }
                }
                for delay in confirmationDelays {
                    do {
                        try await Task.sleep(for: delay)
                        guard let self, self.canAccept(epoch), self.activity == nil else { return }
                        let result = try await provider.subscriptionOverview()
                        try Task.checkCancellation()
                        guard self.canAccept(epoch), self.activity == nil,
                            self.subscription?.generation == generation,
                            case .connected(let member) = result, request.matches(member), member.hostedPage == nil
                        else { return }
                        if member.status == .needsSubscription { continue }
                        guard member.status == .entitled, member.current.canUseServices else { return }
                        self.presentationID = UUID()
                        self.checkout = nil
                        self.snapshot = result
                        self.notice = nil
                        self.stopWatchingCheckout()
                        if let subscription = self.subscription {
                            let token = subscription.beginCheck()
                            subscription.finishCheck(token, snapshot: result)
                        }
                        return
                    } catch ManagedError.unavailable {
                        continue
                    } catch {
                        return
                    }
                }
            }
        }

        var canPair: Bool {
            guard (provider as? any ManagedPairingProvider)?.pairingEnabled == true, provider.availability != .excluded,
                task == nil,
                pairing == nil
            else { return false }
            switch snapshot {
            case .empty: return true
            case .connected(let member): return deviceAccess && member.canManageIdentity
            default: return false
            }
        }

        func beginPairing() {
            guard canPair, isCurrent(), let source = provider as? any ManagedPairingProvider else { return }
            let host: ManagedMembership?
            if case .connected(let member) = snapshot {
                showDevices()
                guard managingDevices else { return }
                host = member
            } else {
                host = nil
            }
            presentationID = UUID()
            pairing = DevicePairing(provider: source, host: host, isCurrent: isCurrent)
        }

        func leavePairing() {
            guard let flow = pairing else { return }
            presentationID = UUID()
            flow.interrupt()
            pairing = nil
            if flow.step == .ended(.paired) || flow.step == .ended(.uncertain) {
                run(.refresh)
            }
        }

        private(set) var snapshot: ManagedSnapshot?
        private(set) var notice: Notice?
        private(set) var activity: Activity?
        private(set) var retryLocalCheck = false
        private var offers: [SubscriptionOffer] = []
        @ObservationIgnored private var offerTask: Task<Void, Never>?
        @ObservationIgnored private var task: Task<Void, Never>?

        init(
            provider: any ManagedProvider, policy: AccountPolicy = .current, subscription: BrowserSubscription? = nil,
            confirmationDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(3)]
                + Array(repeating: .seconds(5), count: 35),
            open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
            isCurrent: @escaping () -> Bool
        ) {
            #if DEBUG
                self.provider = provider
            #else
                self.provider = configuredIdentity(provider)
            #endif
            self.policy = policy
            self.subscription = subscription
            self.confirmationDelays = confirmationDelays
            self.open = open
            self.isCurrent = isCurrent
        }

        var account: ModuleAccount {
            ModuleAccount(
                provider: provider.availability, snapshot: snapshot,
                billingAvailable: policy.origins != nil && provider.supportsHostedBilling, offers: offers)
        }

        private func finishSubscriptionCheck(_ result: ManagedSnapshot?) {
            guard let token = subscriptionCheck else { return }
            subscriptionCheck = nil
            subscription?.finishCheck(token, snapshot: result)
        }

        func close() {
            stopWatchingCheckout()
            offerTask?.cancel()
            offerTask = nil
            offers = []
            finishSubscriptionCheck(nil)
            presentationID = UUID()
            managingDevices = false
            checkout = nil
            pairing?.interrupt()
            pairing = nil
            task?.cancel()
            task = nil
            snapshot = nil
            activity = nil
            notice = nil
            retryLocalCheck = false
        }

        func cancel() {
            guard let previous = activity else { return }
            close()
            retryLocalCheck = previous == .inspect
            notice = previous.cancellation
        }

        func createAccount(savingTo url: URL, preferredInterval: BillingInterval?) {
            guard case .empty = snapshot, activity == nil else { return }
            // Keep the preferred offer first for this pane's billing review only.
            if let preferredInterval, let index = offers.firstIndex(where: { $0.months == preferredInterval }) {
                offers.swapAt(0, index)
            }
            run(.activateAndSave(url))
        }

        func request(_ page: HostedAccountPage) {
            if case .checkoutFor(let interval) = page, !offers.contains(where: { $0.months == interval }) { return }
            guard !managingDevices, let origins = policy.origins,
                let request = HostedAccountRequest(page, origins: origins, provider: provider, snapshot: snapshot)
            else {
                return
            }
            start(request.operation, hosted: request)
        }

        func run(_ operation: ManagedOperation) {
            switch operation {
            case .checkout, .checkoutFor, .portal: return
            case .renameCurrentDevice(let member, _), .manage(let member, .permissions), .manage(let member, .remove):
                guard deviceAccess, case .connected(let current) = snapshot,
                    member.current == current.current,
                    member.checkpoint?.identity == current.checkpoint?.identity,
                    member.checkpoint?.head == current.checkpoint?.head
                else { return }
                start(operation, hosted: nil)
            default: start(operation, hosted: nil)
            }
        }

        func openPane(subscription: Bool) {
            guard snapshot == nil, activity == nil, notice == nil else { return }
            if subscription { loadOffers() }
            start(.inspect, hosted: nil, overview: subscription)
        }

        private func loadOffers() {
            guard policy.origins != nil, provider.supportsHostedBilling else { return }
            offerTask?.cancel()
            offerTask = Task { [weak self, provider] in
                let available = (try? await provider.subscriptionOffers()) ?? []
                guard !Task.isCancelled, let self, self.isCurrent() else { return }
                self.offers = available.sorted { $0.months.rawValue < $1.months.rawValue }
            }
        }

        private func start(_ operation: ManagedOperation, hosted: HostedAccountRequest?, overview: Bool = false) {
            guard checkout == nil, pairing == nil, task == nil, isCurrent(), provider.availability != .excluded else {
                return
            }
            if case .refresh = operation {
                confirmationTask?.cancel()
                confirmationTask = nil
                loadOffers()
            } else {
                stopWatchingCheckout()
            }
            snapshot = nil
            notice = nil
            retryLocalCheck = false
            // Local metadata and backup checks are never fresh subscription evidence.
            switch operation {
            case .renameCurrentDevice, .checkKit, .previewRecovery: break
            default: subscriptionCheck = subscription?.beginCheck()
            }
            presentationID = UUID()
            let pending = Activity(operation)
            activity = pending
            task = Task { @MainActor in
                defer {
                    if !Task.isCancelled {
                        finishSubscriptionCheck(nil)
                        task = nil
                        activity = nil
                        if !deviceAccess { managingDevices = false }
                    }
                }
                do {
                    try Task.checkCancellation()
                    guard isCurrent() else { return }
                    var update = try await provider.perform(operation)
                    try Task.checkCancellation()
                    guard isCurrent() else { return }
                    if overview, case .saved = update {
                        activity = .refresh
                        update = try await provider.subscriptionOverview()
                        try Task.checkCancellation()
                        guard isCurrent() else { return }
                    }
                    if let hosted {
                        let destination = try hosted.destination(for: update)
                        guard provider.supportsHostedBilling else { throw ManagedError.unavailable }
                        if hosted.page != .portal {
                            checkout = Checkout(url: destination)
                            pendingCheckout = hosted
                            watchCheckout()
                        } else {
                            guard open(destination) else { throw ManagedError.unavailable }
                            notice = .browser
                        }
                        return
                    }
                    if case .connected(let member) = update, member.hostedPage != nil { throw ManagedError.invalid }
                    finishSubscriptionCheck(update)
                    snapshot = update
                    notice = confirmation(for: operation, result: update)
                    if case .connected(let member) = update, member.status == .needsSubscription,
                        pendingCheckout?.matches(member) == true
                    {
                        watchCheckout()
                    } else {
                        stopWatchingCheckout()
                    }
                } catch {
                    guard !Task.isCancelled, isCurrent() else { return }
                    if pendingCheckout != nil { watchCheckout() }
                    let failed = activity ?? pending
                    retryLocalCheck = failed == .inspect
                    notice = failure(for: failed, error: error)
                }
            }
        }

        private func confirmation(for operation: ManagedOperation, result: ManagedSnapshot) -> Notice? {
            switch (operation, result) {
            case (.renameCurrentDevice(_, let name), .connected):
                return name.isEmpty ? .nameCleared : .nameSaved
            case (.activateAndSave, .connected): return .created
            case (.replaceKit, .connected): return .replaced
            case (.confirmRecovery, .saved), (.resumeRecovery, .saved): return .recovered
            case (.manage(_, .permissions), .saved), (.manage(_, .remove), .saved): return .accessUpdated
            default: return nil
            }
        }

        private func failure(for action: Activity, error: Error) -> Notice {
            switch action {
            case .inspect: return .inspectFailed
            case .rename: return .renameFailed
            case .verifyKit: return .kitFailed
            case .hosted: return .pageFailed
            default: break
            }
            switch error {
            case ManagedError.storage: return .storage
            case ManagedError.conflict: return .conflict
            case ManagedError.refused: return .refused
            default: return action == .refresh ? .refreshFailed : .changeFailed
            }
        }
    }
#endif
