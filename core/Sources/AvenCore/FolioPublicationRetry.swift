import Foundation

/// Publication retries coalesce edits. A new edit queued during a failed
/// request stays queued even when that failure has no automatic retry.
package struct FolioPublicationRetry {
    package enum Action { case busy, retry, stop }
    package private(set) var delay = Duration.milliseconds(500)

    package init() {}

    package mutating func failed(_ error: Error) -> Action {
        switch error {
        case FolioPublicationError.busy:
            return .busy
        case FolioPublicationError.conflict, ManagedError.conflict, FolioPublicationError.invalid,
            FolioPublicationError.missingMedia, FolioPublicationError.tooLarge, ManagedError.refused:
            return .stop
        default:
            guard delay < .seconds(16) else { return .stop }
            delay *= 2
            return .retry
        }
    }
}

/// Live subscriptions reconnect independently of the queued upload timer.
package struct FolioSubscriptionRetry {
    private var initial = true
    private var delay = Duration.seconds(1)

    package init() {}

    package func needsUpdate(head: Int, revision: Int, pending: Bool, previewReady: Bool) -> Bool {
        initial || head > revision || pending || !previewReady
    }

    package mutating func updated() { initial = false }
    package mutating func received() { delay = .seconds(1) }

    package mutating func disconnected() -> Duration {
        initial = true
        defer { delay = min(.seconds(30), delay * 2) }
        return delay
    }
}
