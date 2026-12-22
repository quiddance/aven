import Foundation

/// One single-flight service per regular browser. The trusted host supplies the
/// preference reader and a worker bound to the same provider. The worker must
/// independently authenticate its device, profile, collection and epoch.
@MainActor
public final class BrowserSync {
    @MainActor
    public final class Permit {
        public let scope: String
        public let revision: Int
        fileprivate weak var owner: BrowserSync?
        fileprivate let deadline: ContinuousClock.Instant

        fileprivate init(_ scope: String, revision: Int, deadline: ContinuousClock.Instant) {
            self.scope = scope
            self.revision = revision
            self.deadline = deadline
        }

        /// Check immediately before sending and again before committing a page.
        public var isCurrent: Bool {
            guard let owner, owner.current === self, deadline > .now, !Task.isCancelled else { return false }
            return owner.enabled(scope)
        }
    }

    public typealias Worker = @MainActor (Permit) async throws -> Void
    private let enabled: (String) -> Bool
    private let work: Worker
    private let interval: Duration
    private var task: Task<Void, Never>?
    private var decision: (scope: String, revision: Int, deadline: ContinuousClock.Instant)?
    private var current: Permit?

    public init(interval: Duration = .seconds(30), enabled: @escaping (String) -> Bool, work: @escaping Worker) {
        precondition(interval > .zero)
        self.interval = interval
        self.enabled = enabled
        self.work = work
    }

    package func authorize(scope: String, revision: Int, until deadline: ContinuousClock.Instant) {
        pause()
        guard !scope.isEmpty, revision > 0, deadline > .now else { return }
        decision = (scope, revision, deadline)
        preferenceChanged()
    }

    package func pause() {
        decision = nil
        current = nil
        task?.cancel()
    }

    package func preferenceChanged() {
        guard let decision, enabled(decision.scope), decision.deadline > .now else {
            current = nil
            task?.cancel()
            return
        }
        guard current == nil else { return }
        let permit = Permit(decision.scope, revision: decision.revision, deadline: decision.deadline)
        permit.owner = self
        current = permit
        // A cancelled transport can finish late. Never open a second writer against its journal.
        let prior = task
        task = Task { @MainActor [weak self, work, interval] in
            await prior?.value
            defer {
                if self?.current === permit { self?.current = nil }
            }
            var failures = 0
            while permit.isCurrent {
                do {
                    try await work(permit)
                    failures = 0
                } catch is CancellationError {
                    return
                } catch {
                    failures = min(failures + 1, 5)
                }
                guard permit.isCurrent else { return }
                do { try await Task.sleep(for: interval * (1 << failures)) } catch { return }
            }
        }
    }

    deinit { task?.cancel() }
}
