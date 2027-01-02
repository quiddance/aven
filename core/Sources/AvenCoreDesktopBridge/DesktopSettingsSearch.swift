import AvenCore
import Foundation

/// One search field per Settings presentation. Native owners supply capability flags, never editor contents.
final class DesktopSettingsSearch {
    typealias Navigation = DesktopSettingsNavigation

    private static let armourTitle = "Aven Armour"
    private static let armourAliases = "content blocking site protection armor"
    private static let tabSwitcherTitle = "Tab switcher"

    enum Feature: Hashable {
        // Pinned Windows owners can expose each of these controls independently.
        case sidebarPosition, fullURL, tabSwitcher
        case general, defaultApps, updates, integrations, blocking, search, providers, downloads, profilePages
        case autofill, shiftClick, glanceOpen, hover, traffic, websites, debugging, chromiumSettings
        case workspaceExport, browserImport
        // The Profiles and Autofill panes can select different profiles from the window.
        case macProfiles, macAutofill, macMultipleProfiles, macSavedDetails, macStreaming
        case macDiagnostics, macSiteProtection, macSiteExceptions
        case macLiveFolderUpdates, macPreviews, macServices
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

        /// Only visible, laid-out static titles in the committed pane qualify.
        func layoutIndex(in pane: Navigation.Pane, titles: [String]) -> Int? {
            guard pane == .section(section) else { return nil }
            var matches = titles.indices.lazy.filter {
                titles[$0].utf8.elementsEqual(title.utf8)
            }.makeIterator()
            guard let index = matches.next(), matches.next() == nil else { return nil }
            return index
        }

        /// Only the demand owner can authorize this change in the committed destination scope.
        func afterClosingExceptions() -> Heading? {
            guard section != .privacy, let updated = DesktopSettingsSearch.closingExceptions(in: features)
            else { return nil }
            return Heading(section: section, title: title, scope: scope, features: updated)
        }
    }

    static func closingExceptions(in features: Set<Feature>) -> Set<Feature>? {
        guard features.contains(.macSiteExceptions), features.isDisjoint(with: [.blocking, .macSiteProtection])
        else { return nil }
        return features.subtracting([.macSiteExceptions]).union([.macSiteProtection])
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
        var sections = navigation.snapshot.rows.map(\.section)
        if case .macOS(_, _, let accessible, let source) = current {
            guard accessible else { return nil }
            if !source { sections.removeAll { $0 == .essentials } }
        }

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
        switch current {
        case .macOS:
            Self.macHeadings(features) { section, heading in
                add(section, heading, heading == Self.armourTitle ? Self.armourAliases : "")
            }
        case .windows:
            Self.windowsHeadings(features, current: current, add: add)
        }
        let results = Results(direct + other, scope: scope, features: features)
        active = results
        return results
    }

    private static func macHeadings(_ features: Set<Feature>, add: (SettingsSection, String) -> Void) {
        for title in [
            "Startup", "Default browser", "Sidebar and address bar", tabSwitcherTitle, "Web transparency", "Updates",
        ] { add(.general, title) }

        add(.privacy, "Space VPN")
        if features.contains(.macDiagnostics) { add(.privacy, "Diagnostics") }
        // Lorica replaces Armour with Site exceptions. The fallback shows both groups inline.
        if features.contains(.macSiteExceptions) {
            add(.privacy, "Site exceptions")
        } else if features.contains(.macSiteProtection) {
            add(.privacy, armourTitle)
        } else if features.contains(.blocking) {
            add(.privacy, armourTitle)
            add(.privacy, "Site exceptions")
        }
        if features.contains(.macProfiles) {
            add(.profiles, "Search")
            add(.profiles, "Command bar search providers")
            if features.contains(.macStreaming) { add(.profiles, "Streaming playback") }
            add(.profiles, "Tabs and downloads")
            add(.profiles, "Browsing data")
        }
        if features.contains(.macAutofill) {
            if features.contains(.macMultipleProfiles) { add(.autofill, "Profile") }
            if features.contains(.macSavedDetails) { add(.autofill, "Saved details") }
            add(.autofill, "Passwords")
            add(.autofill, "Form autofill")
        }
        for title in ["Glance", "Quick View", "Link routing"] { add(.links, title) }
        if features.contains(.macLiveFolderUpdates) { add(.liveFolders, "Profile updates") }
        if features.contains(.macPreviews) {
            add(.essentials, "Previews")
            if features.contains(.macServices) { add(.essentials, "Services") }
        }
        for title in ["Feedback", "Developer tools", "Chromium settings", "Workspace data"] { add(.advanced, title) }
    }

    private static func windowsHeadings(
        _ features: Set<Feature>, current: Navigation.Host, add: (SettingsSection, String?, String) -> Void
    ) {
        if features.contains(.general) { add(.general, "Startup", "restore windows warn before quitting") }
        if features.contains(.defaultApps) { add(.general, "Default browser", "make default web links") }
        switch (features.contains(.sidebarPosition), features.contains(.fullURL)) {
        case (true, true): add(.general, "Sidebar and address bar", "position full URL")
        case (true, false): add(.general, "Sidebar", "position")
        case (false, true): add(.general, "Address bar", "full URL")
        case (false, false): break
        }
        if features.contains(.tabSwitcher) { add(.general, tabSwitcherTitle, "") }
        if current.supportsDetail { add(.general, "Web transparency", "site transparent styles css") }
        if features.contains(.updates) { add(.general, "Updates", "automatic download") }
        if features.contains(.integrations) { add(.privacy, "Space VPN", "connections server gateway protocol") }
        if features.contains(.blocking) {
            add(.privacy, armourTitle, "block ads trackers " + armourAliases)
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
