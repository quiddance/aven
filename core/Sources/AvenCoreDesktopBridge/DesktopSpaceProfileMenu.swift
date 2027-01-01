import AvenCore
import Foundation

/// One inactive Set Profile opening. Only the host knows the Space and profile IDs.
final class DesktopSpaceProfileMenu {
    typealias Scope = DesktopSpaceAccess.Scope
    typealias Availability = DesktopSpaceAccess.Availability
    typealias Source = DesktopSpaceAccess.Source

    enum Effect: Equatable {
        case assign(space: UUID, profile: UUID)
        case newProfile(space: UUID)
    }

    private typealias Delivery = DesktopProfileMenuDelivery<UUID>
    private let delivery = Delivery(.space)
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let scope: Scope
    private let access: DesktopSpaceAccess

    init(scope: Scope, macSource: UUID) {
        self.scope = scope
        access = DesktopSpaceAccess(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace) {
        self.scope = scope
        access = DesktopSpaceAccess(owner: owner)
    }

    func retire() { delivery.retire() }

    private func read(_ source: Source) -> Delivery.Opening? {
        guard let (snapshot, space) = access.target(source, scope: scope, session: session) else { return nil }
        if space.protection != nil {
            return .init(
                profiles: .init(source: snapshot.evidence, ids: [], labels: []), selected: 0, context: space.id)
        }
        let rows = snapshot.profileRows(in: space.id)
        guard let selected = rows.firstIndex(where: \.selected) else { return nil }
        return .init(
            profiles: .init(source: snapshot.evidence, ids: rows.map(\.id), labels: rows.map(\.title)),
            selected: selected, context: space.id)
    }

    func present(_ current: Source) -> Data? { delivery.present(read(current)) }

    func isCurrent(_ current: Source) -> Bool { delivery.isCurrent(read(current)) }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard let (space, profile) = delivery.resolve(bytes, current: read(current)) else { return nil }
        if let profile { return .assign(space: space, profile: profile) }
        return .newProfile(space: space)
    }
}
