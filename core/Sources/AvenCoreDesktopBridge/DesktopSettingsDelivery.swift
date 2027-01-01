import Foundation

protocol DesktopSettingsEvidence: Equatable {
    associatedtype Frame: Encodable
    var scope: DesktopSettingsNavigation.Scope { get }
    var frame: Frame { get }
}

/// One live presentation per settings owner. Only a matching envelope can
/// consume it, including when the enclosed action is malformed or stale.
final class DesktopSettingsDelivery<Evidence: DesktopSettingsEvidence> {
    typealias Scope = DesktopSettingsNavigation.Scope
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

    func resolve<Effect>(_ data: Data, read: (Scope) -> Evidence?, effect: (Evidence, Data) -> Effect?) -> Effect? {
        guard let active else { return nil }
        let prefix = "1|\(active.scope.window.uuidString)|\(session.uuidString)|\(revision)|".utf8
        guard data.starts(with: prefix) else { return nil }
        retire()
        guard data.count <= 128, read(active.scope) == active else { return nil }
        return effect(active, data.dropFirst(prefix.count))
    }
}
