import AvenCore
import Foundation

/// One search field per Settings presentation. Native owners supply capability flags, never editor contents.
final class DesktopSettingsSearch {
    typealias Navigation = DesktopSettingsNavigation

    enum Feature: Hashable {
        case general, defaultApps, updates, integrations, blocking, search, providers, downloads, profilePages
        case autofill, shiftClick, glanceOpen, hover, traffic, websites, debugging, chromiumSettings
        case workspaceExport, browserImport
    }

    struct Suggestion: Equatable {
        let section: SettingsSection
        let heading: String?
        let label: String
    }

    final class Results {
        let rows: [Suggestion]
        var emptyLabel: String? { rows.isEmpty ? "No matching settings" : nil }
        fileprivate let scope: Navigation.Scope
        fileprivate let features: Set<Feature>

        fileprivate init(_ rows: [Suggestion], scope: Navigation.Scope, features: Set<Feature>) {
            self.rows = rows
            self.scope = scope
            self.features = features
        }
    }

    enum Action {
        /// Pass the emitted list and selected index together. Bare Enter has no index.
        case submit(Results, index: Int?)
        case visit(SettingsSection)
        case back
        case dismiss(listOpen: Bool, focused: Bool, hasText: Bool)
    }

    struct Heading: Equatable {
        let section: SettingsSection
        let title: String
        fileprivate let scope: Navigation.Scope
        fileprivate let features: Set<Feature>
    }

    enum Effect: Equatable {
        case clearSearch
        case focusSection(SettingsSection)
        case scrollToTop
        case focusSiteTransparencyLauncher
        case revealAfterLayout(Heading)
    }

    private let navigation: Navigation
    private var active: Results?

    init(_ navigation: Navigation) {
        self.navigation = navigation
    }

    func retire() {
        active = nil
    }

    /// Nil closes the list. A nonempty query with zero matches shows an inert empty label.
    func suggest(
        _ text: String, from scope: Navigation.Scope, current: Navigation.Host, features: Set<Feature>, admitted: Bool
    ) -> Results? {
        guard scope == navigation.snapshot.scope else { return nil }
        active = nil
        guard navigation.accepts(scope, current: current, admitted: admitted) else { return nil }
        // The Windows catalog is ASCII apart from its middle dot. Match C-locale towlower
        // without expanding other Unicode characters into searchable ASCII sequences.
        let folded = text.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
        let query = String(decoding: folded, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !query.isEmpty else { return nil }
        let tokens = query.split { $0 == " " || $0 == "\t" }
        var direct = [Suggestion]()
        var other = [Suggestion]()
        let sections = navigation.snapshot.rows.map(\.section)

        func add(_ section: SettingsSection, _ heading: String? = nil, _ aliases: String = "") {
            guard sections.contains(section) else { return }
            let title = current.staticTitle(section)
            let label = heading.map { $0 + "  ·  " + title } ?? title
            let terms = (label + " " + aliases).lowercased()
            guard tokens.allSatisfy({ terms.contains($0) }) else { return }
            let match = Suggestion(section: section, heading: heading, label: label)
            if label.lowercased().hasPrefix(query) { direct.append(match) } else { other.append(match) }
        }

        for section in sections { add(section) }
        if features.contains(.general) { add(.general, "Startup", "restore windows warn before quitting") }
        if features.contains(.defaultApps) { add(.general, "Default browser", "make default web links") }
        add(.general, "Sidebar and address bar", "position full URL")
        if current.supportsDetail { add(.general, "Web transparency", "site transparent styles css") }
        if features.contains(.updates) { add(.general, "Updates", "automatic download") }
        if features.contains(.integrations) { add(.privacy, "Space VPN", "connections server gateway protocol") }
        if features.contains(.blocking) {
            add(.privacy, "Content blocking", "block ads trackers")
            add(.privacy, "Site exceptions", "allow ads trackers")
        }
        if features.contains(.search) { add(.profiles, "Search", "engine suggestions") }
        if features.contains(.providers) { add(.profiles, "Command bar search providers", "keywords") }
        if features.contains(.downloads) { add(.profiles, "Downloads", "folder location save files") }
        if features.contains(.profilePages) {
            add(.profiles, "Streaming playback", "video protected Widevine candidate sites")
        }
        if features.contains(.autofill) { add(.autofill, "Form autofill", "addresses payment cards") }
        if features.contains(.shiftClick) { add(.links, "Quick View", "shift click") }
        if features.contains(.glanceOpen) { add(.links, "Glance", "external archive shortcut") }
        if features.contains(.hover) { add(.links, "Hover previews", "preview modifier") }
        if features.contains(.traffic) { add(.links, "Traffic Control", "rules routing external links") }
        if features.contains(.websites) { add(.links, "Website Profiles", "rules sites") }
        if features.contains(.debugging) { add(.advanced, "Developer tools", "remote debugging") }
        if features.contains(.chromiumSettings) { add(.advanced, "Chromium settings", "site permissions languages") }
        if !features.isDisjoint(with: [.workspaceExport, .browserImport]) {
            add(.advanced, "Workspace data", "import export backup restore recovery")
        }
        let results = Results(direct + other, scope: scope, features: features)
        active = results
        return results
    }

    /// Nil leaves the action unhandled. Recheck the returned scope before any deferred heading scroll.
    func perform(
        _ action: Action, from scope: Navigation.Scope, current: Navigation.Host, features: Set<Feature>, admitted: Bool
    ) -> [Effect]? {
        guard navigation.accepts(scope, current: current, admitted: admitted) else {
            if active?.scope == scope { active = nil }
            return nil
        }
        let destination: SettingsSection
        var heading: String?
        switch action {
        case .submit(let results, let index):
            guard active === results, results.scope == scope else { return nil }
            guard results.features == features else {
                active = nil
                return nil
            }
            let choice = index ?? 0
            guard results.rows.indices.contains(choice) else { return nil }
            destination = results.rows[choice].section
            heading = results.rows[choice].heading
        case .visit(let section):
            destination = section
        case .dismiss(let listOpen, let focused, let hasText):
            guard listOpen || (focused && hasText) else { return nil }
            active = nil
            return [.clearSearch]
        case .back:
            guard let target = navigation.backTarget,
                navigation.perform(.back, from: scope, current: current, admitted: admitted)
            else { return nil }
            active = nil
            switch target {
            case .siteTransparencyLauncher: return [.clearSearch, .scrollToTop, .focusSiteTransparencyLauncher]
            case .section(let section): return [.clearSearch, .focusSection(section), .scrollToTop]
            }
        }

        let leavingDetail = navigation.backTarget == .siteTransparencyLauncher
        guard navigation.perform(.select(destination), from: scope, current: current, admitted: admitted) else {
            return nil
        }
        active = nil
        var effects: [Effect] = [.clearSearch]
        if leavingDetail { effects += [.scrollToTop, .focusSiteTransparencyLauncher] }
        effects += [.focusSection(destination), .scrollToTop]
        if let heading {
            effects.append(
                .revealAfterLayout(
                    .init(section: destination, title: heading, scope: navigation.snapshot.scope, features: features)))
        }
        return effects
    }

    /// Call both before and after native layout. The host locates only visible static headings.
    func canReveal(_ heading: Heading, current: Navigation.Host, features: Set<Feature>, admitted: Bool) -> Bool {
        navigation.accepts(heading.scope, current: current, admitted: admitted)
            && heading.features == features && navigation.snapshot.pane == .section(heading.section)
    }
}
