import Foundation

package enum UpdateOffer<Staged, Preview> {
    case staged(Staged), preview(Preview)
}

package struct UpdateInteraction<Staged, Preview> {
    package enum RestartDecision { case ignore, refreshOffer, terminate }
    private enum Restart { case idle, preflight, commitAtShutdown }

    package var ready: UpdateOffer<Staged, Preview>?
    private var restart = Restart.idle
    package var restarting: Bool { restart != .idle }
    package var hasUncommittedRelease: Bool { restart == .commitAtShutdown }

    package init() {}

    package mutating func consumePreview() -> Preview? {
        guard case .preview(let preview) = ready else { return nil }
        ready = nil
        return preview
    }

    package mutating func beginRestart(
        checkingQuit: Bool, onboarding: Bool, available: (Staged) -> Bool
    ) -> RestartDecision {
        guard !checkingQuit, !onboarding, !restarting, case .staged(let staged) = ready else { return .ignore }
        guard available(staged) else {
            ready = nil
            return .refreshOffer
        }
        restart = .preflight
        return .terminate
    }

    package mutating func releaseRecorded() {
        if restart == .preflight { restart = .commitAtShutdown }
    }

    package mutating func consumeShutdownCommit() -> Bool {
        guard hasUncommittedRelease else { return false }
        restart = .idle
        return true
    }

    package mutating func endRestart() { restart = .idle }
}

package enum PromptOutcome {
    case accept(String?), cancel, alternate

    package func complete(_ primary: (String?) -> Void, scheduleAlternate: () -> Void) {
        switch self {
        case .accept(let value): primary(value)
        case .cancel: primary(nil)
        case .alternate:
            primary(nil)
            scheduleAlternate()
        }
    }
}

package enum QuitPreference {
    package static let key = "warnBeforeQuitting"
    package static let defaultValue = true

    package static func enabled(_ stored: Bool?) -> Bool { stored ?? defaultValue }

    package static func shouldWarn(enabled: Bool, finishingSmoke: Bool) -> Bool {
        enabled && !finishingSmoke
    }
}

public struct AvenToast: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let message: String
    public let symbol: String
    public let tabID: UUID?

    package static let expiry: Duration = .seconds(3)

    package init(message: String, symbol: String, tabID: UUID? = nil) {
        self.message = message
        self.symbol = symbol
        self.tabID = tabID
    }

    package func matches(_ dismissal: UUID) -> Bool { id == dismissal }
}
