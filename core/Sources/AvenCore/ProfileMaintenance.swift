import Foundation

/// One instance per workspace. All windows use the same schedule and in-flight operations.
package struct ProfileMaintenance {
    private var active = Set<UUID>()
    private var retryAfter: [UUID: ContinuousClock.Instant] = [:]
    private var removing = Set<UUID>()
    private var versions: [UUID: UInt64] = [:]

    package init() {}

    package mutating func begin(_ id: UUID, now: ContinuousClock.Instant = .now) -> Bool {
        guard !active.contains(id), now >= retryAfter[id] ?? now else { return false }
        active.insert(id)
        return true
    }

    package mutating func finish(_ id: UUID, now: ContinuousClock.Instant = .now) {
        active.remove(id)
        retryAfter[id] = now.advanced(by: .seconds(30))
    }

    package mutating func claim(_ receipt: VaultRemoval) -> Bool { removing.insert(receipt.id).inserted }
    package mutating func release(_ receipt: VaultRemoval) { removing.remove(receipt.id) }

    package func version(_ id: UUID) -> UInt64 { versions[id] ?? 0 }

    // Invalidate work already awaiting the provider before publishing a newer user choice.
    package mutating func invalidate(_ id: UUID) {
        versions[id, default: 0] &+= 1
    }
}

/// Native preference writes return a full snapshot. Issue them in order, including across windows.
@MainActor
package final class ProfileSettingsQueue {
    package typealias Operation = (@escaping @MainActor @Sendable () -> Void) -> Void
    private var waiting: [UUID: [Operation]] = [:]

    package init() {}

    package func submit(_ profile: UUID, operation: @escaping Operation) {
        if waiting[profile] != nil {
            waiting[profile]?.append(operation)
        } else {
            waiting[profile] = []
            run(profile, operation)
        }
    }

    private func run(_ profile: UUID, _ operation: Operation) {
        operation { [weak self] in
            guard let self else { return }
            guard let next = waiting[profile]?.first else {
                waiting[profile] = nil
                return
            }
            waiting[profile]?.removeFirst()
            run(profile, next)
        }
    }
}
