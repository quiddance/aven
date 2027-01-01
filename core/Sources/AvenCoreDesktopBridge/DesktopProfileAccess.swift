import AvenCore
import Foundation

/// Each profile picker has its own selection type and generation. Neither a
/// profile switch nor returning to the original profile can retarget an intent.
final class DesktopProfileAccess<Pane> {
    typealias Navigation = DesktopSettingsNavigation

    struct Selection: Equatable {
        let profile: UUID
        let generation: UUID
    }

    struct Target: Equatable {
        let selection: Selection
        let engineRevision: UInt64
    }

    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let workspace: Workspace
        let profile: UUID
        let accessible: Bool
    }

    enum Availability<Engine> {
        case macOS(MacSnapshot, selection: Selection, engine: Engine)
        case windows(selection: Selection, engine: Engine)
    }

    struct Evidence: Equatable {
        let scope: Navigation.Scope
        let selection: Selection
        let style: String
        let ownerRevision: UInt64
        let accessRevision: UInt64?
        let customProviders: [SearchProvider]?
    }

    private let navigation: Navigation
    private let section: SettingsSection
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?

    init(_ section: SettingsSection, navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.section = section
        self.owner = owner
        macSource = nil
    }

    init(_ section: SettingsSection, navigation: Navigation, macSource: UUID) {
        self.navigation = navigation
        self.section = section
        self.macSource = macSource
    }

    func read<Engine>(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability<Engine>,
        session: UUID, selection observed: KeyPath<Engine, Selection>,
        customProviders: KeyPath<Engine, Bool>? = nil
    ) -> (Evidence, Engine)? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(section)
        else { return nil }
        let style: String
        let selection: Selection
        let engine: Engine
        let ownerRevision: UInt64
        switch (host, availability) {
        case (.macOS, .macOS(let mac, let current, let facts)):
            guard mac.source == macSource, mac.scope == scope, mac.profile == current.profile, mac.accessible,
                mac.workspace.profiles.contains(where: { $0.id == current.profile })
            else { return nil }
            style = "mac"
            selection = current
            engine = facts
            ownerRevision = mac.revision
        case (.windows, .windows(let current, let facts)):
            guard let owner, !owner.visiting, owner.profileIsAccessible(current.profile) else { return nil }
            style = "windows"
            selection = current
            engine = facts
            ownerRevision = owner.revision
        default: return nil
        }
        guard selection == engine[keyPath: observed], selection.profile != scope.window, selection.profile != session
        else { return nil }
        var providers: [SearchProvider]?
        if let customProviders, engine[keyPath: customProviders] {
            let workspace: Workspace
            switch availability {
            case .macOS(let mac, _, _): workspace = mac.workspace
            case .windows:
                guard let snapshot = owner?.rawSnapshot else { return nil }
                workspace = snapshot
            }
            let profiles = workspace.profiles.filter { $0.id == selection.profile }
            guard profiles.count == 1 else { return nil }
            providers = profiles[0].preferences?.searchProviders ?? []
        }
        let evidence = Evidence(
            scope: scope, selection: selection, style: style,
            ownerRevision: ownerRevision, accessRevision: owner?.protectedAccessRevision, customProviders: providers)
        return (evidence, engine)
    }
}
