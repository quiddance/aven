import AvenCore
import Foundation

/// One inactive General pane. Supply a single observation on the owner thread for each call.
final class DesktopGeneralSettings {
    typealias Navigation = DesktopSettingsNavigation

    struct Frame {
        let revision: UInt64
        let startup, sidebar, switcher: Data
    }

    enum Effect: Equatable {
        case startup(DesktopStartupSettings.Effect)
        case sidebar(DesktopSidebarSettings.Effect)
        case macSwitcher(TabSwitcherPreferences)
        case windowsSwitcherApplied
    }

    enum Facts: Equatable {
        case macOS(
            scope: Navigation.Scope, source: UUID, revision: UInt64, restore: Bool, warn: Bool,
            position: SidebarPosition, fullURL: Bool, switcher: TabSwitcherPreferences)
        case windows(canRestore: Bool, canWarn: Bool, canPosition: Bool, canFullURL: Bool)

        fileprivate var inputs:
            (
                startup: DesktopStartupSettings.Availability, sidebar: DesktopSidebarSettings.Availability,
                switcher: DesktopTabSwitcherSettings.MacSnapshot?
            )
        {
            switch self {
            case .macOS(
                let scope, let source, let revision, let restore, let warn, let position, let fullURL, let value):
                return (
                    .macOS(restore: restore, warn: warn),
                    .macOS(
                        .init(scope: scope, source: source, revision: revision, position: position, fullURL: fullURL)),
                    .init(scope: scope, source: source, revision: revision, value: value)
                )
            case .windows(let restore, let warn, let position, let fullURL):
                return (
                    .windows(canRestore: restore, canWarn: warn),
                    .windows(canPosition: position, canFullURL: fullURL), nil
                )
            }
        }
    }

    private let startup: DesktopStartupSettings
    private let sidebar: DesktopSidebarSettings
    private let switcher: DesktopTabSwitcherSettings
    private var active: (window: UUID, facts: Facts)?

    var revision: UInt64 { startup.revision }
    /// A rejected current action consumes the frame. A foreign callback leaves it active.
    var activeRevision: UInt64? { active == nil ? nil : revision }
    var startupSession: UUID { startup.session }
    var sidebarSession: UUID { sidebar.session }
    var switcherSession: UUID { switcher.session }

    init(navigation: Navigation, owner: DesktopWorkspace) {
        startup = DesktopStartupSettings(navigation: navigation, owner: owner)
        sidebar = DesktopSidebarSettings(navigation: navigation, owner: owner)
        switcher = DesktopTabSwitcherSettings(navigation: navigation, owner: owner)
    }

    init(navigation: Navigation, macSource: UUID) {
        startup = DesktopStartupSettings(navigation: navigation)
        sidebar = DesktopSidebarSettings(navigation: navigation, macSource: macSource)
        switcher = DesktopTabSwitcherSettings(navigation: navigation, macSource: macSource)
    }

    func retire() {
        active = nil
        startup.retire()
        sidebar.retire()
        switcher.retire()
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, facts: Facts) -> Frame? {
        retire()
        let inputs = facts.inputs
        // Never short-circuit. Even a denied presentation reserves a revision in every group.
        let first = startup.present(from: scope, current: current, admitted: admitted, availability: inputs.startup)
        let second = sidebar.present(from: scope, current: current, admitted: admitted, availability: inputs.sidebar)
        let third = switcher.present(from: scope, current: current, admitted: admitted, mac: inputs.switcher)
        guard let first, let second, let third, revision == sidebar.revision, revision == switcher.revision,
            Set([startupSession, sidebarSession, switcherSession]).count == 3
        else {
            retire()
            return nil
        }
        active = (scope.window, facts)
        return Frame(revision: revision, startup: first, sidebar: second, switcher: third)
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, facts: Facts) throws -> Effect? {
        guard let active else { return nil }
        let sessions = [startupSession, sidebarSession, switcherSession]
        guard
            let target = sessions.first(where: {
                data.starts(with: "1|\(active.window.uuidString)|\($0.uuidString)|\(revision)|".utf8)
            })
        else { return nil }

        // Consume before validation, including failed or throwing Windows writes.
        self.active = nil
        defer { retire() }
        guard facts == active.facts else { return nil }
        let inputs = facts.inputs
        if target == startupSession {
            return startup.resolve(data, current: current, admitted: admitted, availability: inputs.startup).map(
                Effect.startup)
        }
        if target == sidebarSession {
            return sidebar.resolve(data, current: current, admitted: admitted, availability: inputs.sidebar).map(
                Effect.sidebar)
        }
        if let mac = inputs.switcher {
            return switcher.resolveMac(data, current: current, admitted: admitted, mac: mac).map(Effect.macSwitcher)
        }
        return try switcher.apply(data, current: current, admitted: admitted) ? .windowsSwitcherApplied : nil
    }
}
