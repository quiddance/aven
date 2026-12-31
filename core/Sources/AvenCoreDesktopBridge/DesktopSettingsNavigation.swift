import AvenCore
import Foundation

/// One inactive projection per Settings presentation. The host owns admission and pane effects.
final class DesktopSettingsNavigation {
    enum Host: Equatable {
        /// Pass SettingsNavigation.accountStatus after the native module/build gate.
        case macOS(account: ManagedServiceStatus, accountTitle: String?, profileAccessible: Bool, browserSource: Bool)
        /// Pass SiteTransparencySettings::Available for this window's callbacks.
        case windows(siteTransparency: Bool)

        fileprivate var account: ManagedServiceStatus {
            if case .macOS(let status, _, _, _) = self { return status }
            return .excluded
        }

        fileprivate var supportsDetail: Bool {
            if case .windows(let supported) = self { return supported }
            return true
        }

        fileprivate func title(_ section: SettingsSection) -> String {
            switch (self, section) {
            case (.windows, .icon): "App Icon"
            case (.macOS(_, let title?, _, _), .account): title
            default: section.rawValue
            }
        }
    }

    struct Scope: Equatable {
        let window: UUID
        fileprivate let revision = UUID()
    }

    enum Group: String {
        case browsing = "Browsing"
        case app = "App"
    }

    struct Row: Equatable {
        let section: SettingsSection
        let group: Group?
        let title: String
    }

    enum Pane: Equatable {
        case section(SettingsSection)
        case siteTransparency
        case lockedProfile
        case missingBrowserSource
    }

    struct Snapshot {
        let scope: Scope
        let rows: [Row]
        let selected: SettingsSection
        let pane: Pane
        let canOpenSiteTransparency: Bool
        /// Only the nested General destination. Windows also has independent section history.
        let detailBackLabel: String?
    }

    enum Action {
        case select(SettingsSection)
        case openSiteTransparency
        case backToGeneral
    }

    // Native sidebar order differs from the command catalog's CaseIterable order.
    private static let groups: [(Group?, [SettingsSection])] = [
        (nil, [.general, .account]),
        (.browsing, [.privacy, .profiles, .autofill, .links, .liveFolders, .essentials]),
        (.app, [.shortcuts, .icon, .advanced]),
    ]

    private var scope: Scope
    private var host: Host
    private var location = SettingsLocation()

    init(window: UUID, host: Host) {
        scope = Scope(window: window)
        self.host = host
    }

    private var pane: Pane {
        if case .macOS(_, _, let accessible, let source) = host {
            if !accessible { return .lockedProfile }
            if location.section == .essentials && !source { return .missingBrowserSource }
        }
        return location.showsSiteTransparency ? .siteTransparency : .section(location.section)
    }

    private var canOpenSiteTransparency: Bool {
        host.supportsDetail && pane == .section(.general)
    }

    var snapshot: Snapshot {
        let rows = Self.groups.flatMap { group, sections in
            sections.filter { $0.isAvailable(account: host.account) }.map {
                Row(section: $0, group: group, title: host.title($0))
            }
        }
        let back: String
        switch host {
        case .macOS: back = "Back to General"
        case .windows: back = "Back"
        }
        return Snapshot(
            scope: scope, rows: rows, selected: location.section, pane: pane,
            canOpenSiteTransparency: canOpenSiteTransparency,
            detailBackLabel: location.showsSiteTransparency ? back : nil)
    }

    /// Refresh even on same-valued inputs when the owner replaces the profile or admission context.
    @discardableResult
    func refresh(window: UUID, host: Host) -> Bool {
        guard window == scope.window else { return false }
        switch (self.host, host) {
        case (.macOS, .macOS), (.windows, .windows): break
        default: return false
        }
        self.host = host
        scope = Scope(window: window)
        if !location.section.isAvailable(account: host.account) {
            location = SettingsLocation()
        }
        if !host.supportsDetail { location.showsSiteTransparency = false }
        return true
    }

    /// Recheck the native gate and current capabilities before consuming a scoped request.
    @discardableResult
    func perform(_ action: Action, from source: Scope, current: Host, admitted: Bool) -> Bool {
        guard source == scope else { return false }
        guard current == host else {
            refresh(window: source.window, host: current)
            return false
        }
        guard admitted else { return false }
        switch action {
        case .select(let section):
            guard section.isAvailable(account: host.account) else { return false }
            location.section = section
        case .openSiteTransparency:
            guard canOpenSiteTransparency else { return false }
            location.showsSiteTransparency = true
        case .backToGeneral:
            guard location.showsSiteTransparency else { return false }
            location.showsSiteTransparency = false
        }
        scope = Scope(window: source.window)
        return true
    }
}
