import AvenCore
import Foundation

/// Windows opts into routes supported by the presenting window. The catalog
/// can only narrow that set for private sessions and detached windows.
struct DesktopCommandCatalog: OptionSet {
    let rawValue: Int32

    static let downloads = Self(rawValue: 1)
    static let media = Self(rawValue: 2)
    static let spaces = Self(rawValue: 4)
    static let archive = Self(rawValue: 8)
    static let shortcuts = Self(rawValue: 16)
    static let settings = Self(rawValue: 32)
    static let chromium = Self(rawValue: 64)
    static let detached = Self(rawValue: 128)
    static let pin = Self(rawValue: 256)
    static let duplicate = Self(rawValue: 512)
    static let split = Self(rawValue: 1024)
    static let all: Self = [
        .downloads, .media, .spaces, .archive, .shortcuts, .settings, .chromium, .pin, .duplicate, .split,
    ]

    func actions(
        in workspace: Workspace, space: AvenSpace, isPrivate: Bool, privateOverrides: [String: ShortcutOverride]? = nil
    ) -> [CommandAction] {
        let scope: DesktopShortcutScope = isPrivate ? .privateWindow : .regular
        let detached = contains(.detached)
        let overrides = isPrivate ? privateOverrides : workspace.shortcutOverrides(for: .windows)
        let bindings = desktopWindowsShortcuts(overrides, scope: scope)
        let tab = space.tabs.first { $0.id == space.selectedTabID }
        var state = BrowserMenuState()
        state.isPrivate = isPrivate
        state.browserIsKey = true
        state.hasKeyWindow = true
        state.hasEngine = true
        state.selectedTab = tab
        state.page.exists = tab != nil
        state.canControlSplit = space.activeSplit != nil
        state.canAddSplit = tab != nil && space.visibleTabIDs.count < SplitLayout.limit
        let permitsSplit = space.tabs.filter { space.visibleTabIDs.contains($0.id) }.allSatisfy {
            $0.pendingWebNavigation != true && workspace.permitsDesktopSplitPane($0, in: space)
        }
        var commands: [BrowserCommand] = []
        if contains(.downloads) { commands.append(.downloads) }
        if contains(.media) { commands.append(.media) }
        if contains(.spaces), !isPrivate, !detached { commands.append(.spaces) }
        if contains(.archive), !isPrivate { commands.append(.archive) }
        if contains(.shortcuts) {
            commands += [.newTab, .openLocation, .copyURL, .find, .reload, .forceReload, .zoomIn, .zoomOut]
            if !isPrivate && !detached {
                if contains(.pin) { commands += [.pinTab, .resetPin] }
                if contains(.duplicate) { commands.append(.duplicateTab) }
                if contains(.split) { commands += [.addSplit, .rotateSplits] }
            }
        }
        if contains(.settings), !isPrivate { commands.append(.settings) }
        var actions = commands.compactMap { command -> CommandAction? in
            guard scope.accepts(command) else { return nil }
            var restriction: String?
            if let tab {
                if ((command == .addSplit || (command == .rotateSplits && state.canControlSplit)) && !permitsSplit)
                    || ([.pinTab, .duplicateTab].contains(command) && !isDesktopPage(tab.url))
                {
                    restriction = "Open a website first"
                } else if command == .pinTab, space.split(containing: tab.id) != nil {
                    restriction = "Remove the tab from Split View first"
                }
            }
            return CommandAction.browser(
                command, state: state, shortcutLabels: (bindings[command] ?? []).map(desktopShortcutDisplay),
                restriction: restriction)
        }
        if contains(.settings), !isPrivate {
            actions += CommandAction.settings().map { item in
                switch item.target {
                case .settings(.icon):
                    CommandAction(.settings(.icon), "App Icon", category: item.category)
                default: item
                }
            }
        }
        if contains(.chromium), !isPrivate {
            actions += CommandAction.chromium
            if tab.map({ workspace.profile(forTab: $0.id) == space.profileID }) ?? true {
                actions.append(CommandAction.siteSettings(for: tab))
            }
        }
        return actions
    }

    // Restore only destinations the catalog itself can produce. Reconstruct
    // parameterized pages to reject extra parameters, authorities and fragments.
    static func permitsSettings(_ url: URL) -> Bool {
        if CommandAction.chromium.contains(where: { $0.target == .chromium(url.absoluteString) }) { return true }
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            items.count == 1, let item = items.first, let value = item.value
        else { return false }
        switch item.name {
        case "search":
            return CommandAction.settingsSearch("settings " + value)?.target == .chromium(url.absoluteString)
        case "site":
            guard let source = URL(string: value, encodingInvalidCharacters: false), isDesktopPage(source) else {
                return false
            }
            return PageActionPresentation.siteSettingsURL(for: source) == url
        default: return false
        }
    }

    static func identifier(_ target: CommandAction.Target) -> String? {
        switch target {
        case .command(let command): command.rawValue
        case .settings(let section) where !section.isAvailable(account: .excluded): nil
        case .settings(.icon): "settings/App Icon"
        case .settings(let section): "settings/" + section.rawValue
        case .chromium(let address): address
        case .siteSettings: "siteSettings"
        default: nil
        }
    }
}
