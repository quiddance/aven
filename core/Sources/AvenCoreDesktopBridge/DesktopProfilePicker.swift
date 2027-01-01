import AvenCore
import Foundation

/// Inactive Profiles header. The host routes the returned selection to the
/// Profiles pane only. This owner never assigns Spaces or removes a profile.
final class DesktopProfilePicker {
    typealias Navigation = DesktopSettingsNavigation
    private typealias Access = DesktopProfilePresentation.Access
    typealias Selection = DesktopProfilePresentation.Selection
    typealias MacSnapshot = DesktopProfilePresentation.MacSnapshot

    enum Availability {
        case macOS(MacSnapshot, selection: Selection, accessible: Set<UUID>)
        case windows(selection: Selection)
    }

    enum Effect: Equatable {
        case select(Selection)
        case create(Selection)
        case edit(Selection)
        case confirmRemove(Selection)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let profiles: [String]
        let selected: Int
        let spaces: UInt32
        let canRemove: Bool
    }

    private struct Presentation: DesktopSettingsEvidence {
        let access: Access.Evidence
        let ids: [UUID]
        let frame: Frame
        var scope: Navigation.Scope { access.scope }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.access == rhs.access && lhs.ids == rhs.ids && lhs.frame == rhs.frame
                && lhs.frame.profiles.elementsEqual(rhs.frame.profiles) { $0.utf8.elementsEqual($1.utf8) }
        }

        func effect(_ action: Data) -> Effect? {
            if action.elementsEqual("manage|new".utf8) { return .create(access.selection) }
            if action.elementsEqual("manage|edit".utf8) { return .edit(access.selection) }
            if frame.canRemove, action.elementsEqual("manage|remove".utf8) { return .confirmRemove(access.selection) }
            let prefix = "select|".utf8
            guard action.starts(with: prefix),
                let index = Int(String(decoding: action.dropFirst(prefix.count), as: UTF8.self)),
                action.elementsEqual("select|\(index)".utf8), ids.indices.contains(index), index != frame.selected
            else { return nil }
            return .select(Selection(profile: ids[index], generation: UUID()))
        }
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let access: Access
    private weak var owner: DesktopWorkspace?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        access = Access(.profiles, navigation: navigation, owner: owner)
        self.owner = owner
    }

    init(navigation: Navigation, macSource: UUID) {
        access = Access(.profiles, navigation: navigation, macSource: macSource)
    }

    func retire() {
        delivery.retire()
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability
    ) -> Data? {
        guard let data = delivery.present({ read(scope, current, admitted, availability) }), data.count <= 64 * 1024
        else {
            retire()
            return nil
        }
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        checked(current, admitted, availability) != nil
    }

    func resolve(_ bytes: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        guard let latest = checked(current, admitted, availability) else { return nil }
        return delivery.resolve(bytes, read: { _ in latest }) { $0.effect($1) }
    }

    /// Observe revocation even on late events whose envelope will be ignored.
    private func checked(_ current: Navigation.Host, _ admitted: Bool, _ availability: Availability) -> Presentation? {
        var latest: Presentation?
        let matches = delivery.isCurrent { scope in
            latest = read(scope, current, admitted, availability)
            return latest
        }
        if !matches { retire(); return nil }
        return latest
    }

    static func validLabel(_ name: String) -> Bool {
        name.utf8.count <= 4096 && name.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
            && !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Presentation? {
        let facts: Access.Availability<Selection>
        switch availability {
        case .macOS(let sample, let selected, _): facts = .macOS(sample, selection: selected, engine: selected)
        case .windows(let selected): facts = .windows(selection: selected, engine: selected)
        }
        guard
            let (evidence, selected) = access.read(
                scope, host, admitted, facts, session: session, selection: \.self)
        else { return nil }

        let workspace: Workspace
        let accessible: (UUID) -> Bool
        switch availability {
        case .macOS(let sample, _, let grants):
            workspace = sample.workspace
            accessible = grants.contains
        case .windows:
            guard let owner, let snapshot = owner.rawSnapshot else { return nil }
            workspace = snapshot
            accessible = { owner.protectedAccess.isProfileAccessible($0, in: snapshot) }
        }
        guard
            let (ids, labels) = Self.choices(
                in: workspace, window: scope.window, session: session, accessible: accessible),
            let index = ids.firstIndex(of: selected.profile),
            let spaces = UInt32(exactly: workspace.spaces.lazy.filter { $0.profileID == selected.profile }.count)
        else { return nil }
        // Both native menus gate the confirmation on all profiles. Reference
        // checks belong to the separate removal operation.
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: evidence.style,
            profiles: labels, selected: index, spaces: spaces, canRemove: workspace.profiles.count > 1)
        return Presentation(access: evidence, ids: ids, frame: frame)
    }

    static func choices(
        in workspace: Workspace, window: UUID, session: UUID, accessible: (UUID) -> Bool
    ) -> (ids: [UUID], labels: [String])? {
        var seen = Set<UUID>()
        var ids: [UUID] = []
        var labels: [String] = []
        for profile in workspace.profiles {
            guard seen.insert(profile.id).inserted, profile.id != window, profile.id != session else {
                return nil
            }
            guard accessible(profile.id) else { continue }
            guard ids.count < 256, Self.validLabel(profile.name) else { return nil }
            ids.append(profile.id)
            labels.append(profile.name)
        }
        return (ids, labels)
    }
}
