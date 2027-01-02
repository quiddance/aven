import Foundation

/// Each rule mounts a picker with its own copy of the labels. The sheet
/// also mounts one picker for the draft profile or fallback destination.
struct DesktopSettingsPickerBudget: Equatable {
    private let bytes: Int

    init(labels: [String], overhead: Int = 0) {
        bytes = labels.reduce(overhead) { $0 + $1.utf8.count + 64 }
    }

    func fits(ruleCount: Int) -> Bool {
        (0...4096).contains(ruleCount) && (1...(1 << 20)).contains(bytes)
            && ruleCount + 1 <= (8 << 20) / bytes
    }
}

protocol DesktopDeliveryScope: Equatable {
    var window: UUID { get }
}

extension DesktopDeliveryScope {
    func action(in data: Data, session: UUID, revision: UInt64) -> Data? {
        let prefix = "1|\(window.uuidString)|\(session.uuidString)|\(revision)|".utf8
        guard data.starts(with: prefix) else { return nil }
        return data.dropFirst(prefix.count)
    }
}

extension DesktopSettingsNavigation.Scope: DesktopDeliveryScope {}

protocol DesktopSettingsEvidence: Equatable {
    associatedtype Scope: DesktopDeliveryScope
    associatedtype Frame: Encodable
    var scope: Scope { get }
    var frame: Frame { get }
}

/// One live presentation per settings owner. An admitted matching envelope
/// consumes it, including when the enclosed action is malformed or stale.
final class DesktopSettingsDelivery<Evidence: DesktopSettingsEvidence> {
    typealias Scope = Evidence.Scope
    let session = UUID()
    private(set) var revision: UInt64 = 0
    private var active: Evidence?

    func retire() {
        active = nil
    }

    func present(_ read: () -> Evidence?) -> Data? {
        retire()
        guard revision < .max else { return nil }
        revision += 1
        guard let next = read(), let data = try? JSONEncoder().encode(next.frame) else { return nil }
        active = next
        return data
    }

    func isCurrent(_ read: (Scope) -> Evidence?) -> Bool {
        guard let active else { return false }
        return read(active.scope) == active
    }

    /// A focused editor can replace its own evidence without issuing a new
    /// revision or reactivating a consumed envelope.
    func updateCurrent(_ read: (Scope) -> Evidence?, edit: (inout Evidence) -> Bool) -> Evidence? {
        guard let original = active, read(original.scope) == original else { return nil }
        var next = original
        guard edit(&next), next.scope == original.scope, active == original else { return nil }
        active = next
        return next
    }

    func resolve<Effect>(
        _ data: Data, accepts: (Data) -> Bool = { _ in true }, read: (Scope) -> Evidence?,
        effect: (Evidence, Data) -> Effect?
    ) -> Effect? {
        guard let active, let action = active.scope.action(in: data, session: session, revision: revision),
            accepts(action)
        else { return nil }
        retire()
        guard data.count <= 128, read(active.scope) == active else { return nil }
        return effect(active, action)
    }
}
