import AvenCore
import Foundation

/// One inactive confirmation for a picker request. A successful response is
/// only a proposal. No scripts, site data or workspace records are changed.
final class DesktopProfileRemoval {
    typealias Navigation = DesktopSettingsNavigation
    typealias Selection = DesktopProfilePicker.Selection
    typealias Availability = DesktopProfilePicker.Availability
    private typealias Access = DesktopProfilePresentation.Access

    enum Effect: Equatable {
        case cancel
        case blocked(Selection)
        case remove(Selection)
    }

    private struct Evidence: Equatable {
        let access: Access.Evidence
        let name: Data
        let icon: Data?
    }

    private let confirmation = DesktopRemovalConfirmation<Evidence>()
    var session: UUID { confirmation.session }
    private let scope: Navigation.Scope
    private let target: Selection
    private let access: Access
    private weak var owner: DesktopWorkspace?

    init(navigation: Navigation, owner: DesktopWorkspace, target: Selection) {
        scope = navigation.snapshot.scope
        self.target = target
        access = Access(.profiles, navigation: navigation, owner: owner)
        self.owner = owner
    }

    init(navigation: Navigation, macSource: UUID, target: Selection) {
        scope = navigation.snapshot.scope
        self.target = target
        access = Access(.profiles, navigation: navigation, macSource: macSource)
    }

    func retire() {
        confirmation.retire()
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability
    ) -> Data? {
        confirmation.present {
            guard scope == self.scope, let (evidence, _, name) = read(current, admitted, availability) else {
                return nil
            }
            return (evidence, evidence.access.style, name)
        }
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        checked(current, admitted, availability) != nil
    }

    func resolve(
        _ bytes: Data, current: Navigation.Host, admitted: Bool, availability: Availability, isImporting: Bool
    ) -> Effect? {
        guard let workspace = checked(current, admitted, availability), let reply = confirmation.resolve(bytes)
        else { return nil }
        if reply == .cancel { return .cancel }
        if case .windows = current {
            guard let owner else { return nil }
            if owner.settingsProfileHasLiveReferences(target.profile) { return .blocked(target) }
        }
        guard workspace.canRemoveProfile(target.profile, isImporting: isImporting) else { return .blocked(target) }
        return .remove(target)
    }

    private func checked(_ current: Navigation.Host, _ admitted: Bool, _ availability: Availability) -> Workspace? {
        guard let active = confirmation.active, let (latest, workspace, _) = read(current, admitted, availability),
            latest == active
        else {
            retire()
            return nil
        }
        return workspace
    }

    private func read(
        _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> (Evidence, Workspace, String)? {
        let facts: Access.Availability<Selection>
        switch availability {
        case .macOS(let sample, let selected, let accessible):
            guard accessible.contains(target.profile) else { return nil }
            facts = .macOS(sample, selection: selected, engine: target)
        case .windows(let selected):
            facts = .windows(selection: selected, engine: target)
        }
        guard let (binding, _) = access.read(scope, host, admitted, facts, session: session, selection: \.self)
        else { return nil }
        let workspace: Workspace
        switch availability {
        case .macOS(let sample, _, _): workspace = sample.workspace
        case .windows:
            guard let snapshot = owner?.rawSnapshot else { return nil }
            workspace = snapshot
        }
        guard workspace.profiles.count > 1, Set(workspace.profiles.map(\.id)).count == workspace.profiles.count,
            let profile = workspace.profiles.first(where: { $0.id == target.profile }),
            binding.style == "mac" || DesktopProfilePicker.validLabel(profile.name)
        else { return nil }
        let evidence = Evidence(
            access: binding, name: Data(profile.name.utf8), icon: profile.icon.map { Data($0.utf8) })
        return (evidence, workspace, binding.style == "mac" ? "" : profile.name)
    }
}
