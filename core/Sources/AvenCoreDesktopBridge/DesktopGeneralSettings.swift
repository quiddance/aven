import AvenCore
import Foundation

/// One inactive General pane. Supply a single observation on the owner thread for each call.
final class DesktopGeneralSettings {
    typealias Navigation = DesktopSettingsNavigation

    struct Frame {
        let revision: UInt64
        let startup, sidebar, switcher: Data
        let defaultBrowser: Data?
    }

    enum Effect: Equatable {
        case startup(DesktopStartupSettings.Effect)
        case sidebar(DesktopSidebarSettings.Effect)
        case macSwitcher(TabSwitcherPreferences)
        case windowsSwitcherApplied
        case macMakeDefault, windowsOpenDefaultApps
    }

    enum DefaultBrowser: Equatable {
        enum Status: String, CaseIterable {
            case checking, unavailable, neither, http, https, both
        }

        case macOS
        case windows(canOpen: Bool, status: Status)

        fileprivate struct Payload: Encodable {
            let version = 1
            let window, session: UUID
            let revision: UInt64
            let canOpen: Bool
            let status: String
        }

        fileprivate func payload(for host: Navigation.Host, window: UUID, session: UUID, revision: UInt64) -> Payload? {
            switch (self, host) {
            case (.macOS, .macOS):
                return Payload(window: window, session: session, revision: revision, canOpen: true, status: "macOS")
            case (.windows(let canOpen, let status), .windows):
                return Payload(
                    window: window, session: session, revision: revision, canOpen: canOpen, status: status.rawValue)
            default: return nil
            }
        }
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
    private var active: (window: UUID, facts: Facts, browser: DefaultBrowser?)?
    let defaultBrowserSession = UUID()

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

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, facts: Facts,
        defaultBrowser: DefaultBrowser? = nil
    ) -> Frame? {
        retire()
        let inputs = facts.inputs
        // Never short-circuit. Even a denied presentation reserves a revision in every group.
        let first = startup.present(from: scope, current: current, admitted: admitted, availability: inputs.startup)
        let second = sidebar.present(from: scope, current: current, admitted: admitted, availability: inputs.sidebar)
        let third = switcher.present(from: scope, current: current, admitted: admitted, mac: inputs.switcher)
        guard let first, let second, let third, revision == sidebar.revision, revision == switcher.revision,
            Set([startupSession, sidebarSession, switcherSession, defaultBrowserSession]).count == 4
        else {
            retire()
            return nil
        }
        var bytes: Data?
        if let defaultBrowser {
            guard
                let payload = defaultBrowser.payload(
                    for: current, window: scope.window, session: defaultBrowserSession, revision: revision),
                let encoded = try? JSONEncoder().encode(payload)
            else {
                retire()
                return nil
            }
            bytes = encoded
        }
        active = (scope.window, facts, defaultBrowser)
        return Frame(revision: revision, startup: first, sidebar: second, switcher: third, defaultBrowser: bytes)
    }

    func resolve(
        _ data: Data, current: Navigation.Host, admitted: Bool, facts: Facts, defaultBrowser: DefaultBrowser? = nil
    ) throws -> Effect? {
        guard let active else { return nil }
        var sessions = [startupSession, sidebarSession, switcherSession]
        if active.browser != nil { sessions.append(defaultBrowserSession) }
        func prefix(_ id: UUID) -> String {
            "1|\(active.window.uuidString)|\(id.uuidString)|\(revision)|"
        }
        guard
            let target = sessions.first(where: {
                data.starts(with: prefix($0).utf8)
            })
        else { return nil }

        // Consume before validation, including failed or throwing Windows writes.
        self.active = nil
        defer { retire() }
        guard facts == active.facts, defaultBrowser == active.browser else { return nil }
        let inputs = facts.inputs
        if target == defaultBrowserSession {
            guard data.elementsEqual((prefix(target) + "default|open").utf8),
                sidebar.isCurrent(current: current, admitted: admitted, availability: inputs.sidebar)
            else { return nil }
            switch defaultBrowser {
            case .macOS: return .macMakeDefault
            case .windows(true, _): return .windowsOpenDefaultApps
            default: return nil
            }
        }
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
