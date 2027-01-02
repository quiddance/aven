import AvenCore
import Foundation

/// One inactive General pane. Supply a single observation on the owner thread for each call.
final class DesktopGeneralSettings {
    typealias Navigation = DesktopSettingsNavigation

    struct Frame {
        let revision: UInt64
        let startup, sidebar, switcher: Data
        let defaultBrowser: Data?
        let transparency: Data?
        let updates: Data?
    }

    enum Effect: Equatable {
        case updates(DesktopUpdateSettings.Request)
        case startup(DesktopStartupSettings.Effect)
        case sidebar(DesktopSidebarSettings.Effect)
        case macSwitcher(TabSwitcherPreferences)
        case windowsSwitcherApplied
        case macMakeDefault, windowsOpenDefaultApps
        case macTransparency(Bool), windowsTransparencyApplied, siteTransparencyOpened
    }

    /// Supply the Mac value from the same store observation as Facts. On Windows
    /// sample the live style service again before dispatch, even for detail requests.
    enum Transparency: Equatable {
        case macOS(enabled: Bool)
        case windows(readable: Bool)
    }

    private struct TransparencyFrame: Encodable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let enabled, readable: Bool
    }

    private struct Presentation {
        let scope: Navigation.Scope
        let facts: Facts
        let browser: DefaultBrowser?
        let transparency: Transparency?
        let displayed: TransparencyFrame?
        let updates: DesktopUpdateSettings?
    }

    enum DefaultBrowser: Equatable {
        enum Status: String, CaseIterable {
            case checking, unavailable, neither, http, https, both
        }

        case macOS
        case windows(canOpen: Bool, status: Status)

        var openEffect: Effect? {
            switch self {
            case .macOS: .macMakeDefault
            case .windows(true, _): .windowsOpenDefaultApps
            case .windows(false, _): nil
            }
        }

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
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private var active: Presentation?
    let updatesSession = UUID()
    let transparencySession = UUID()
    let defaultBrowserSession = UUID()

    var revision: UInt64 { startup.revision }
    /// A rejected current action consumes the frame. A foreign callback leaves it active.
    var activeRevision: UInt64? { active == nil ? nil : revision }
    var startupSession: UUID { startup.session }
    var sidebarSession: UUID { sidebar.session }
    var switcherSession: UUID { switcher.session }

    init(navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.owner = owner
        startup = DesktopStartupSettings(navigation: navigation, owner: owner)
        sidebar = DesktopSidebarSettings(navigation: navigation, owner: owner)
        switcher = DesktopTabSwitcherSettings(navigation: navigation, owner: owner)
    }

    init(navigation: Navigation, macSource: UUID) {
        self.navigation = navigation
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
        defaultBrowser: DefaultBrowser? = nil, transparency: Transparency? = nil, updates: DesktopUpdateSettings? = nil
    ) -> Frame? {
        retire()
        let inputs = facts.inputs
        // Never short-circuit. Even a denied presentation reserves a revision in every group.
        let first = startup.present(from: scope, current: current, admitted: admitted, availability: inputs.startup)
        let second = sidebar.present(from: scope, current: current, admitted: admitted, availability: inputs.sidebar)
        let third = switcher.present(from: scope, current: current, admitted: admitted, mac: inputs.switcher)
        guard let first, let second, let third, revision == sidebar.revision, revision == switcher.revision,
            Set([
                startupSession, sidebarSession, switcherSession, defaultBrowserSession, transparencySession,
                updatesSession,
            ]).count
                == 6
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
        var displayed: TransparencyFrame?
        var transparencyBytes: Data?
        if let transparency {
            guard let frame = transparencyFrame(transparency, host: current, window: scope.window),
                let encoded = try? JSONEncoder().encode(frame)
            else {
                retire()
                return nil
            }
            displayed = frame
            transparencyBytes = encoded
        }
        var updatesBytes: Data?
        if let updates {
            guard
                let payload = updates.payload(
                    for: current, window: scope.window, session: updatesSession, revision: revision),
                let encoded = try? JSONEncoder().encode(payload), encoded.count <= 32 * 1024
            else {
                retire()
                return nil
            }
            updatesBytes = encoded
        }
        active = Presentation(
            scope: scope, facts: facts, browser: defaultBrowser, transparency: transparency, displayed: displayed,
            updates: updates)
        return Frame(
            revision: revision, startup: first, sidebar: second, switcher: third, defaultBrowser: bytes,
            transparency: transparencyBytes, updates: updatesBytes)
    }

    func resolve(
        _ data: Data, current: Navigation.Host, admitted: Bool, facts: Facts, defaultBrowser: DefaultBrowser? = nil,
        transparency: Transparency? = nil, updates: DesktopUpdateSettings? = nil
    ) throws -> Effect? {
        guard let active else { return nil }
        var sessions = [startupSession, sidebarSession, switcherSession]
        if active.browser != nil { sessions.append(defaultBrowserSession) }
        if active.displayed != nil { sessions.append(transparencySession) }
        if active.updates != nil { sessions.append(updatesSession) }
        func prefix(_ id: UUID) -> String {
            "1|\(active.scope.window.uuidString)|\(id.uuidString)|\(revision)|"
        }
        guard
            let target = sessions.first(where: {
                data.starts(with: prefix($0).utf8)
            })
        else { return nil }

        // Consume before validation, including failed or throwing Windows writes.
        self.active = nil
        defer { retire() }
        guard facts == active.facts, defaultBrowser == active.browser, transparency == active.transparency,
            DesktopUpdateSettings.unchanged(active.updates, updates)
        else {
            return nil
        }
        let inputs = facts.inputs
        if target == updatesSession {
            guard data.count <= 128,
                sidebar.isCurrent(current: current, admitted: admitted, availability: inputs.sidebar),
                let payload = updates?.payload(
                    for: current, window: active.scope.window, session: target, revision: revision)
            else { return nil }
            return payload.request(data.dropFirst(prefix(target).utf8.count)).map(Effect.updates)
        }
        if target == transparencySession {
            guard let frame = active.displayed, frame.readable,
                sidebar.isCurrent(current: current, admitted: admitted, availability: inputs.sidebar)
            else { return nil }
            if data.elementsEqual((prefix(target) + "sites|open").utf8) {
                return navigation.perform(
                    .openSiteTransparency, from: active.scope, current: current, admitted: admitted)
                    ? .siteTransparencyOpened : nil
            }
            let suffix = frame.enabled ? "transparency|0" : "transparency|1"
            guard data.elementsEqual((prefix(target) + suffix).utf8) else { return nil }
            if case .macOS = current { return .macTransparency(!frame.enabled) }
            return try applyTransparency(!frame.enabled)
        }
        if target == defaultBrowserSession {
            guard data.elementsEqual((prefix(target) + "default|open").utf8),
                sidebar.isCurrent(current: current, admitted: admitted, availability: inputs.sidebar)
            else { return nil }
            return defaultBrowser?.openEffect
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

    private func transparencyFrame(_ input: Transparency, host: Navigation.Host, window: UUID) -> TransparencyFrame? {
        guard navigation.snapshot.canOpenSiteTransparency else { return nil }
        let enabled, readable: Bool
        switch (host, input) {
        case (.macOS, .macOS(let value)):
            enabled = value
            readable = true
        case (.windows(true), .windows(let available)):
            guard let workspace = owner?.snapshot else { return nil }
            readable = available
            enabled = available && (workspace.preferences ?? BrowserPreferences()).transparentWebContent
        default: return nil
        }
        return TransparencyFrame(
            window: window, session: transparencySession, revision: revision,
            enabled: enabled, readable: readable)
    }

    private func applyTransparency(_ enabled: Bool) throws -> Effect? {
        guard let owner else { return nil }
        try owner.mutate { workspace in
            guard (workspace.preferences ?? BrowserPreferences()).transparentWebContent != enabled,
                workspace.updateBrowserPreferences({ $0.transparentWebContent = enabled }) != nil
            else { throw WorkspaceStatus.invalid }
        }
        guard let saved = owner.snapshot, (saved.preferences ?? BrowserPreferences()).transparentWebContent == enabled
        else { throw WorkspaceStatus.invalid }
        return .windowsTransparencyApplied
    }
}
