import Foundation

/// A quit decision applies only to the unsaved revisions covered by the prompt.
package enum FolioQuit {
    package enum Choice { case cancel, retry, discard }
    package typealias Ask = @MainActor (Int, @escaping @MainActor (Choice) -> Void) -> Void
    package typealias CheckPages = @MainActor (@escaping (Bool) -> Void) -> Void

    @MainActor
    package static func confirm<Revision: Equatable>(
        pending: @escaping () -> [UUID: Revision], save: @escaping (UUID) -> Void,
        ask: @escaping Ask, checkPages: @escaping CheckPages, completion: @escaping (Bool) -> Void
    ) {
        for id in pending().keys { save(id) }
        let failed = pending()
        func retry() {
            confirm(pending: pending, save: save, ask: ask, checkPages: checkPages, completion: completion)
        }
        func covered() -> Bool {
            pending().allSatisfy { failed[$0.key] == $0.value }
        }
        func proceed() {
            // Another window can change while either kind of sheet is open.
            // Check pages after the Folio decision, then revalidate that decision.
            checkPages { allowed in
                guard allowed else { completion(false); return }
                if covered() { completion(true) } else { retry() }
            }
        }
        guard !failed.isEmpty else { proceed(); return }
        ask(failed.count) { choice in
            switch choice {
            case .cancel:
                completion(false)
            case .discard where covered():
                // Termination can still be vetoed. Keep the edits until the process exits.
                proceed()
            case .discard, .retry:
                retry()
            }
        }
    }
}
