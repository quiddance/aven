import Foundation

package enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General", account = "Account", privacy = "Privacy", profiles = "Profiles"
    case autofill = "Passwords & Autofill", links = "Links", shortcuts = "Shortcuts"
    case liveFolders = "Live Folders"
    case essentials = "Dynamic Essentials"
    case icon = "Dock Icon", advanced = "Advanced"
    package var id: String { rawValue }
    package func isAvailable(account: @autoclosure () -> ManagedServiceStatus) -> Bool {
        self != .account || account() != .excluded
    }

    package var summary: String? {
        switch self {
        case .general, .icon, .account: nil
        case .privacy: "Control ad and tracker blocking and manage exceptions for individual sites."
        case .profiles: "Keep browsing data separate. Assign profiles to Spaces from the Space menu."
        case .autofill: "Manage password saving and autofill for each browsing profile."
        case .links: "Choose how links open in Glance, Quick View, and your Spaces."
        case .liveFolders: "Configure profile connections and show their folders in any Space using that profile."
        case .essentials: "Choose where Essentials appear and how they preview signed-in services."
        case .shortcuts: "Change or disable Aven’s keyboard shortcuts."
        case .advanced: "Manage browser tools, Chromium settings, and workspace exports."
        }
    }
}

package enum ShortcutCategory: String, CaseIterable {
    case windows = "Windows & App"
    case tabs = "Tabs & Pins"
    case spaces = "Spaces & Profiles"
    case splits = "Split View"
    case navigation = "Navigation"
    case page = "Page Tools"
    case library = "Sidebar & Library"
    case editing = "Editing & Clipboard"

    package init(_ command: BrowserCommand) {
        switch command {
        case .newWindow, .closeWindow, .privateWindow, .settings, .glance, .minimize, .fullscreen, .hideApp,
            .hideOthers, .quit:
            self = .windows
        case .newTab, .closeTab, .reopenTab, .nextTab, .previousTab, .recentTab, .previousRecentTab,
            .closeRecentTab, .openRecentTab, .tab1, .tab2, .tab3, .tab4, .tab5, .tab6, .tab7, .tab8, .lastTab,
            .pinTab, .resetPin, .replacePin, .newFolder, .duplicateTab, .muteTab, .clearTabs, .moveTabUp, .moveTabDown:
            self = .tabs
        case .newSpace, .newProfile, .editSpace, .spaceTheme, .spaceIcon, .resetSpacePins, .nextSpace,
            .previousSpace, .space1, .space2, .space3, .space4, .space5, .space6, .space7, .space8, .space9,
            .spaces:
            self = .spaces
        case .addSplit, .moveSplitLeft, .moveSplitRight, .moveSplitUp, .moveSplitDown, .rotateSplits, .closeSplit:
            self = .splits
        case .openLocation, .openFile, .newDocument, .back, .forward, .reload, .forceReload, .stop,
            .focusBrowserToolbar:
            self = .navigation
        case .sharePage, .find, .findNext, .findPrevious, .zoomIn, .zoomOut, .resetZoom,
            .viewSource, .reader, .printPage, .savePage, .developerMode, .developerTools, .console, .inspectElements:
            self = .page
        case .sidebar, .library, .downloads, .media, .archive, .clearArchive, .history, .dismissFeature:
            self = .library
        case .undo, .redo, .cut, .copy, .paste, .pasteMatchingStyle, .selectAll, .copyURL, .copyExactURL,
            .copyMarkdown, .copyQuote, .pasteAsTab:
            self = .editing
        }
    }
}

package enum WorkspaceMigrationMode: String, Identifiable, Sendable {
    case links, backup

    package var id: Self { self }
    package var title: String {
        switch self {
        case .links: return "Import Browser Links"
        case .backup: return "Restore Aven Backup"
        }
    }
}

package struct SettingsLocation {
    package var section = SettingsSection.general {
        didSet { showsSiteTransparency = false }
    }
    package var showsSiteTransparency = false
    package var migration: WorkspaceMigrationMode?

    package init() {}
}

package struct AutofillPreferenceState {
    package let value: Bool
    package let managed: Bool
    package let available: Bool

    package init(snapshot: [String: Any], key: String) {
        value = snapshot[key] as? Bool ?? false
        managed = (snapshot["managedAutofillSettings"] as? [String])?.contains(key) == true
        available = snapshot[key] != nil
    }
}

extension Workspace {
    package func settingsProfile(_ requested: UUID?, fallback: UUID) -> UUID {
        if let requested, profiles.contains(where: { $0.id == requested }) { return requested }
        return fallback
    }

    package func canAddWebsiteRule(_ input: String, profile: UUID?) -> Bool {
        guard let profile, protectedSpace(forProfile: profile) == nil, profiles.contains(where: { $0.id == profile }),
            let host = WebsiteProfile.host(from: input)
        else { return false }
        return WebsiteProfile.allowsAssignment(for: host)
    }

    package func shortcutTitle(_ command: BrowserCommand, on platform: ShortcutPlatform = .current) -> String {
        if let index = BrowserCommand.numberedSpaces.firstIndex(of: command), spaces.indices.contains(index) {
            return "Go to “\(spaces[index].name)”"
        }
        return command.title(on: platform)
    }

    package func matchingShortcuts(
        _ query: String, on platform: ShortcutPlatform = .current, bindings: [BrowserCommand: [ShortcutBinding]],
        display: (ShortcutBinding) -> String
    ) -> [BrowserCommand] {
        BrowserCommand.catalogCommands.filter { command in
            guard !command.isMobileOnly else { return false }
            if BrowserCommand.legacySpaceEditorCommands.contains(command),
                bindings[command]?.isEmpty != false
            {
                return false
            }
            if let index = BrowserCommand.numberedSpaces.firstIndex(of: command), !spaces.indices.contains(index) {
                return false
            }
            return query.isEmpty || shortcutTitle(command, on: platform).localizedCaseInsensitiveContains(query)
                || (command == .copyURL && command.title.localizedCaseInsensitiveContains(query))
                || ShortcutCategory(command).rawValue.localizedCaseInsensitiveContains(query)
                || bindings[command]?.contains(where: { display($0).localizedCaseInsensitiveContains(query) }) == true
        }
    }
}

package struct TrafficRulesDraft {
    package var rules: [TrafficRule] = []
    package var fallback = "glance"
    package var testURL = ""

    private struct Saved: Equatable {
        var rules: [TrafficRule]
        var target: UUID?
        var glance: Bool

        init(_ workspace: Workspace) {
            let preferences = workspace.preferences ?? BrowserPreferences()
            rules = preferences.trafficRules
            target = preferences.defaultLinkSpaceID
            glance = preferences.externalLinksInGlance
        }
    }

    private var original: Saved?
    package private(set) var unavailable: String?

    package init() {}

    package init(workspace: Workspace, locked: Set<UUID>) {
        let saved = Saved(workspace)
        original = saved
        rules = saved.rules.filter { workspace.spaceIndex($0.spaceID) != nil }
        // Match externalDestination when older preferences contain both choices.
        fallback = saved.glance ? "glance" : saved.target?.uuidString ?? "current"
        self = refreshed(in: workspace, locked: locked)
    }

    // Check the authoritative routing state, not a projection with protected rules already removed.
    // Once withdrawn a draft cannot reappear, even if the same Space unlocks again.
    package func refreshed(in workspace: Workspace, locked: Set<UUID>) -> Self {
        guard unavailable == nil, let original else { return self }
        let saved = Saved(workspace)
        var hidden = Self()
        if saved.rules.contains(where: { locked.contains($0.spaceID) })
            || saved.target.map(locked.contains) == true
            || rules.contains(where: { locked.contains($0.spaceID) })
            || UUID(uuidString: fallback).map(locked.contains) == true
        {
            hidden.unavailable = "Unlock protected Spaces to edit Traffic Control."
        } else if saved != original {
            hidden.unavailable = "Routing settings changed. Reopen Traffic Control to see the latest rules."
        } else {
            return self
        }
        return hidden
    }

    package func isValid(in workspace: Workspace) -> Bool {
        let validFallback =
            fallback == "glance" || fallback == "current"
            || workspace.spaces.contains { $0.id.uuidString == fallback }
        return unavailable == nil && original != nil && validFallback
            && rules.allSatisfy {
                !BrowserEditorInput.name($0.pattern).isEmpty && workspace.spaceIndex($0.spaceID) != nil
            }
    }

    package func preview(in workspace: Workspace) -> String? {
        guard unavailable == nil, let url = URL(string: testURL),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            url.host?.isEmpty == false
        else { return nil }
        if let target = workspace.trafficSpace(for: url, rules: rules) { return target.name }
        return fallback == "glance"
            ? "Glance"
            : workspace.spaces.first { $0.id.uuidString == fallback }?.name ?? "Current Space"
    }

    package mutating func move(_ id: UUID, by offset: Int) {
        if let index = rules.firstIndex(where: { $0.id == id }), rules.indices.contains(index + offset) {
            rules.swapAt(index, index + offset)
        }
    }

    package func applying(in workspace: Workspace, locked: Set<UUID>) -> BrowserPreferences? {
        guard refreshed(in: workspace, locked: locked).isValid(in: workspace) else { return nil }
        var preferences = workspace.preferences ?? BrowserPreferences()
        preferences.trafficRules = rules
        preferences.externalLinksInGlance = fallback == "glance"
        preferences.defaultLinkSpaceID = UUID(uuidString: fallback)
        return preferences
    }
}

extension ProfilePreferences {
    package func hasSearchProvider(named name: String, excluding id: UUID? = nil) -> Bool {
        searchProviders.contains {
            $0.id != id
                && $0.name.compare(BrowserEditorInput.name(name), options: [.caseInsensitive, .diacriticInsensitive])
                    == .orderedSame
        }
    }
}

extension BrowserPreferences {
    package func transparencyHosts(catalog: Set<String>, matching query: String) -> [String] {
        catalog.union(siteTransparencyRules.map(\.host))
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }.sorted()
    }

    package func customTransparencyRule(for host: String) -> SiteTransparencyRule? {
        siteTransparencyRules.first { $0.host == host }
    }
}

extension SiteTransparencyRule {
    package static func draft(for host: String, inheriting rule: SiteTransparencyRule?) -> SiteTransparencyRule {
        if let rule, rule.host == host { return rule }
        return SiteTransparencyRule(host: host, enabled: rule?.enabled ?? true, cleanup: rule?.cleanup ?? [:])
    }
}

package enum StyleUpdatePresentation {
    case updating, checked(Date), initial

    package init(updating: Bool, lastChecked: Date?) {
        if updating {
            self = .updating
        } else if let lastChecked {
            self = .checked(lastChecked)
        } else {
            self = .initial
        }
    }
}

package struct RemoteDebuggingPresentation {
    package enum Status {
        case off, starting, timedOut, endpoint(String)
    }

    package enum Phase: Int32 {
        case unavailable, off, starting, timedOut, ready

        package init(enabled: Bool, allowed: Bool, hasEndpoint: Bool, timedOut: Bool) {
            if !allowed {
                self = .unavailable
            } else if !enabled {
                self = .off
            } else if hasEndpoint {
                self = .ready
            } else {
                self = timedOut ? .timedOut : .starting
            }
        }
    }

    package static let timeout: Duration = .seconds(5)
    package let enabled: Bool
    package let allowed: Bool
    package let status: Status

    package init(enabled: Bool, allowed: Bool, address: String, timedOut: Bool) {
        self.enabled = enabled && allowed
        self.allowed = allowed
        let endpoint = Self.displayEndpoint(address) ?? ""
        switch Phase(enabled: enabled, allowed: allowed, hasEndpoint: !endpoint.isEmpty, timedOut: timedOut) {
        case .unavailable, .off: status = .off
        case .starting: status = .starting
        case .timedOut: status = .timedOut
        case .ready: status = .endpoint(endpoint)
        }
    }

    // Chromium supplies a numeric loopback address and a canonical decimal port.
    private static func displayEndpoint(_ address: String) -> String? {
        guard let separator = address.lastIndex(of: ":") else { return nil }
        let host = address[..<separator]
        let digits = address[address.index(after: separator)...]
        guard host == "127.0.0.1" || host == "[::1]",
            let port = UInt16(digits), port > 0, digits == String(port)
        else { return nil }
        var endpoint = URLComponents()
        endpoint.scheme = "ws"
        endpoint.host = String(host)
        endpoint.port = Int(port)
        endpoint.path = "/devtools/browser"
        return endpoint.string
    }
}
