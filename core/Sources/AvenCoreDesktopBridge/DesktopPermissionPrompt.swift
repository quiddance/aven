import AvenCore
import Foundation

/// Inactive, synchronous projection. All callbacks run on the browser owner's serial executor.
final class DesktopPermissionPrompt {
    struct Scope: Equatable {
        let page: DesktopPageNavigation.Identity
        /// Fresh for each native request, including replacement on an unchanged document.
        let generation: UUID
    }

    struct Request: Equatable {
        let scope: Scope
        var quiet: Bool
        var allowsOnce: Bool
        /// Native presentation eligibility, including foreground, sheet and admission checks.
        var eligible: Bool
        /// True only after native presentation, never inferred from a request to open.
        var visible: Bool
        /// Native decision gate, including the Windows delay. Dismiss does not require it.
        var canDecide: Bool
    }

    struct Presentation {
        let token: UUID
        let present: Bool
        let allowsOnce: Bool
        let canDecide: Bool
    }

    enum Decision: Equatable {
        case allow, allowOnce, block, dismiss
    }

    struct Target: Equatable {
        let scope: Scope
        let decision: Decision
    }

    private let window: UUID
    private let read: () -> Request?
    private var prompt = PermissionPromptState<Scope>()
    private var active: (token: UUID, request: Request)?
    private var busy = false
    private var retired = false
    private var current: Scope?
    private var generations = Set<UUID>()

    init(window: UUID, read: @escaping () -> Request?) {
        self.window = window
        self.read = read
    }

    func retire() {
        retired = true
        clear()
        generations.removeAll()
    }

    private func clear() {
        active = nil
        current = nil
        prompt.observe(nil)
    }

    private func sample() -> Request? {
        guard !retired, let request = read(), !retired, request.scope.page.window == window else {
            clear()
            return nil
        }
        if current != request.scope {
            clear()
            guard generations.insert(request.scope.generation).inserted else { return nil }
            current = request.scope
            prompt.observe(request.scope)
        }
        return request
    }

    func refresh() -> Presentation? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        active = nil
        guard let request = sample() else { return nil }
        return publish(request)
    }

    private func presented(_ request: Request) -> Bool {
        prompt.presented(request.scope, quiet: request.quiet, keyWindow: request.eligible)
    }

    private func publish(_ request: Request) -> Presentation {
        let token = UUID()
        active = (token, request)
        let present = presented(request)
        return Presentation(
            token: token, present: present, allowsOnce: request.allowsOnce,
            canDecide: present && request.visible && request.canDecide)
    }

    private func matches(_ expected: Request, dismissing: Bool) -> Bool {
        guard var live = sample() else { return false }
        // Escape and outside dismissal remain valid across the native decision delay.
        if dismissing { live.canDecide = expected.canDecide }
        return live == expected
    }

    private func consume(_ token: UUID, dismissing: Bool = false) -> Request? {
        guard let current = active, current.token == token else { return nil }
        active = nil
        guard current.request.eligible, matches(current.request, dismissing: dismissing) else { return nil }
        return current.request
    }

    func open(_ token: UUID) -> Presentation? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        guard let request = consume(token), !request.visible else { return nil }
        prompt.open(request.scope)
        return publish(request)
    }

    /// Close may replace the owner synchronously. Only return a target for immediate use.
    func resolve(_ decision: Decision, token: UUID, close: () -> Void) -> Target? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        guard let request = consume(token, dismissing: decision == .dismiss), request.visible, presented(request),
            decision == .dismiss || request.canDecide,
            decision != .allowOnce || request.allowsOnce
        else { return nil }
        close()
        var closed = request
        closed.visible = false
        guard matches(closed, dismissing: decision == .dismiss),
            prompt.answer(request.scope, once: decision == .allowOnce, allowsOnce: request.allowsOnce)
        else { return nil }
        return Target(scope: request.scope, decision: decision)
    }
}
