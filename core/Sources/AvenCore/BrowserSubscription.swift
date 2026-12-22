import Foundation
import Observation

/// A device-wide presentation hint. Each service still authorizes each operation.
public enum SubscriptionStatus: Equatable, Sendable {
    case excluded, unknown, checking, signedOut, inactive, active, unavailable

    public var isSubscribed: Bool { self == .active }

    fileprivate static func resolve(_ snapshot: ManagedSnapshot) -> Self {
        switch snapshot {
        case .empty, .closed: return .signedOut
        case .connected(let member):
            guard member.current.canUseServices, member.checkpoint != nil, member.hostedPage == nil else {
                return .unavailable
            }
            switch member.status {
            case .entitled: return .active
            case .needsSubscription: return .inactive
            default: return .unavailable
            }
        default: return .unavailable
        }
    }
}

/// Owned by one browser, shared across its regular windows. No identity or billing data is cached.
@MainActor @Observable
public final class BrowserSubscription {
    private var value: SubscriptionStatus
    public var status: SubscriptionStatus {
        let current = value
        if let deadline, deadline <= .now { return .unknown }
        return current
    }

    @ObservationIgnored private var provider: (any ManagedProvider)?
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var monitoring = false
    @ObservationIgnored private var deadline: ContinuousClock.Instant?
    @ObservationIgnored package private(set) var generation: UInt64 = 0
    package nonisolated static let refreshInterval = Duration.seconds(2 * 60 * 60)
    @ObservationIgnored package private(set) var sync: BrowserSync?
    @ObservationIgnored private let scope: (ManagedMembership) -> String?
    private let lifetime: Duration
    private let modules: ModuleRegistry?

    package init(
        provider: (any ManagedProvider)? = nil, modules: ModuleRegistry? = nil,
        lifetime: Duration = BrowserSubscription.refreshInterval, sync: BrowserSync? = nil,
        scope: @escaping (ManagedMembership) -> String? = { _ in nil }
    ) {
        self.sync = sync
        self.scope = scope
        self.lifetime = lifetime
        self.modules = modules
        switch provider?.availability {
        case nil, .excluded, .disabled, .unavailable: self.provider = nil
        default: self.provider = provider
        }
        value = self.provider == nil ? .excluded : .unknown
        modules?.update(subscription: value)
    }

    /// Start once for a regular browser. The first check runs after startup yields.
    package func startMonitoring() {
        guard provider != nil, !monitoring else { return }
        monitoring = true
        guard value != .checking else { return }
        schedule(at: deadline ?? .now)
    }

    /// The continuous clock includes sleep. A late wake runs one check, then
    /// schedules from its completion instead of replaying missed intervals.
    private func schedule(at instant: ContinuousClock.Instant) {
        timer?.cancel()
        let token = generation
        timer = Task { @MainActor [weak self] in
            do { try await Task.sleep(until: instant, clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled, token == generation else { return }
            timer = nil
            deadline = nil
            if monitoring {
                await refresh()
            } else {
                publish(.unknown)
            }
        }
    }

    /// An explicit paid-feature action may check a saved identity without opening Settings.
    /// Opening ordinary browser surfaces and reading status never initiate work.
    package func refresh() async {
        guard let provider, !Task.isCancelled else { return }
        if let check {
            await check.value
            return
        }
        guard value != .checking else { return }
        let token = beginCheck()
        let request = Task { @MainActor [weak self] in
            do {
                try Task.checkCancellation()
                let local = try await provider.perform(.inspect)
                try Task.checkCancellation()
                let result: ManagedSnapshot
                switch local {
                case .empty: result = .empty
                case .saved: result = try await provider.subscriptionOverview()
                default: throw ManagedError.invalid
                }
                try Task.checkCancellation()
                self?.finishCheck(token, snapshot: result)
            } catch {
                self?.finishCheck(token, snapshot: nil)
            }
        }
        check = request
        await request.value
    }

    /// A newer account operation always supersedes older results, including work in another window.
    package func beginCheck() -> UInt64 {
        guard provider != nil else { return generation }
        reset()
        publish(.checking)
        return generation
    }

    package func finishCheck(_ token: UInt64, snapshot: ManagedSnapshot?) {
        guard provider != nil, token == generation, value == .checking else { return }
        check = nil
        let next = snapshot.map(SubscriptionStatus.resolve) ?? .unavailable
        let until = ContinuousClock.now.advanced(by: lifetime)
        if next == .active || next == .inactive || next == .signedOut {
            deadline = until
            schedule(at: until)
        } else if monitoring {
            // Fail closed and try again on the normal cadence. A manual check
            // or checkout result can supersede this timer immediately.
            schedule(at: until)
        }
        publish(next)
        if token == generation, next == .active, case .connected(let member) = snapshot,
            let binding = scope(member)
        {
            sync?.authorize(scope: binding, revision: member.revision, until: until)
        }
    }

    package func shutdown() {
        reset()
        monitoring = false
        provider = nil
        publish(.excluded)
    }

    private func reset() {
        generation &+= 1
        check?.cancel()
        check = nil
        timer?.cancel()
        timer = nil
        deadline = nil
    }

    private func publish(_ status: SubscriptionStatus) {
        sync?.pause()
        value = status
        modules?.update(subscription: status)
    }
}
