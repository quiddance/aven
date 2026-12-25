import Foundation

package struct BrowserMenuRow: Identifiable {
    package let id: UUID
    package let title: String
    package let icon: String?
    package let selected: Bool

    init(id: UUID, title: String, icon: String? = nil, selected: Bool = false) {
        self.id = id
        self.title = title
        self.icon = icon
        self.selected = selected
    }
}

package struct SpaceColumn: Identifiable {
    package let space: AvenSpace
    package let profileName: String
    package let selected: Bool
    package let canMoveLeft: Bool
    package let canMoveRight: Bool
    package var id: UUID { space.id }
}

extension Workspace {
    package var spaceMenuRows: [BrowserMenuRow] {
        spaces.map { BrowserMenuRow(id: $0.id, title: $0.name, selected: $0.id == selectedSpaceID) }
    }

    package func profileMenuRows(inSpace id: UUID) -> [BrowserMenuRow] {
        let profile = spaceIndex(id).map { spaces[$0].profileID }
        return profilesAvailable(toSpace: id).map {
            BrowserMenuRow(id: $0.id, title: $0.name, icon: $0.icon, selected: $0.id == profile)
        }
    }

    package func tabMenuRows(
        inSpace space: AvenSpace, selectedTab: UUID?, openTabIDs: Set<UUID> = []
    ) -> [BrowserMenuRow] {
        space.sidebarTabIDs(openTabIDs: openTabIDs).map { id in
            BrowserMenuRow(
                id: id, title: space.tabs.first(where: { $0.id == id })?.displayTitle ?? "Tab",
                selected: id == selectedTab)
        }
    }

    package var recentArchiveMenuRows: [BrowserMenuRow] {
        (archivedTabs ?? []).suffix(12).reversed().map { BrowserMenuRow(id: $0.id, title: $0.tab.displayTitle) }
    }

    package var spaceColumns: [SpaceColumn] {
        let names = Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return spaces.enumerated().map { index, space in
            SpaceColumn(
                space: space, profileName: names[space.profileID] ?? "", selected: space.id == selectedSpaceID,
                canMoveLeft: index > 0, canMoveRight: index < spaces.count - 1)
        }
    }

    package func canExportSpace(_ space: AvenSpace) -> Bool {
        guard space.protection == nil, spaces.count >= 2, space.tabs.contains(where: { $0.folioID == nil }) else {
            return false
        }
        let tree = FolderTree(pathsIn: space)
        return space.folders.allSatisfy { tree.canContain($0.id) || $0.live != nil }
    }
    package var canDeleteSpace: Bool { spaces.count >= 2 }

    package func faviconTab(for url: URL, profile: UUID) -> AvenTab? {
        for space in spaces {
            if let tab = space.tabs.first(where: { $0.url == url && ($0.profileID ?? space.profileID) == profile }) {
                return tab
            }
        }
        return archivedTabs?.first(where: { $0.profileID == profile && $0.tab.url == url })?.tab
    }
}

package struct MenuPageState {
    package var exists = false
    package var hasURL = false
    package var canGoBack = false
    package var canGoForward = false
    package var loading = false
    package var zoom = 1.0
    package var reloadCommand: BrowserCommand { loading ? .stop : .reload }

    package init() {}
}

package struct MenuCommandStatus {
    package var enabled: Bool
    package var title: String?
    package var checked: Bool?
}

package struct BrowserMenuState {
    package var isPrivate = false
    package var hasKeyWindow = false
    package var browserIsKey = false
    package var browserHasSheet = false
    package var fullScreen = false
    package var checkingQuit = false
    package var openingPrivateWindow = false
    package var hasEngine = false
    package var regularWindowCount = 0
    package var page = MenuPageState()
    package var auxiliary: MenuPageState?
    package var auxiliaryHandlesCommand = false
    package var spaceCount = 0
    package var selectedTab: AvenTab?
    package var sidebarVisible = true
    package var developerMode = false
    package var findHasQuery = false
    package var canClear = false
    package var readerAvailable = false
    package var hasArchive = false
    package var hasPins = false
    package var canControlSplit = false
    package var canAddSplit = false

    package init() {}

    package static func allowsDuringOnboarding(_ command: BrowserCommand?) -> Bool {
        [.quit, .hideApp, .hideOthers].contains(command)
    }

    package func status(for command: BrowserCommand) -> MenuCommandStatus {
        var status = MenuCommandStatus(enabled: true)
        switch command {
        case .newWindow:
            status.enabled = !checkingQuit && regularWindowCount < 32
            return status
        case .privateWindow:
            status.enabled = hasEngine && !openingPrivateWindow && !checkingQuit
            return status
        default: break
        }
        if isPrivate && (command.requiresRegularWorkspace || [.glance, .history].contains(command)) {
            return MenuCommandStatus(enabled: false)
        }
        if command == .fullscreen { status.title = fullScreen ? "Exit Full Screen" : "Enter Full Screen" }
        if [
            .settings, .glance, .openFile, .hideApp, .hideOthers, .quit, .closeWindow, .closeTab, .minimize,
            .fullscreen,
            .pasteMatchingStyle,
        ].contains(command) {
            status.enabled = hasKeyWindow
            return status
        }
        if command == .sharePage {
            status.enabled = auxiliary?.hasURL == true || (browserIsKey && page.hasURL)
            return status
        }
        if auxiliaryHandlesCommand, let auxiliary {
            status.enabled =
                pageCommand(command, page: auxiliary)
                ?? ([.closeTab, .newTab, .openLocation].contains(command) || auxiliary.exists)
            return status
        }
        guard browserIsKey && !browserHasSheet else { return MenuCommandStatus(enabled: false) }
        if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) {
            status.enabled = index < spaceCount
            return status
        }
        switch command {
        case .sidebar: status.title = sidebarVisible ? "Hide Sidebar" : "Show Sidebar"
        case .developerMode: status.checked = developerMode; status.enabled = selectedTab != nil
        case .pinTab:
            status.title = selectedTab?.pinned == true ? "Unpin Tab" : "Pin Tab"; status.enabled = selectedTab != nil
        case .muteTab:
            status.title = selectedTab?.muted == true ? "Unmute Tab" : "Mute Tab"; status.enabled = selectedTab != nil
        case .findNext, .findPrevious: status.enabled = page.exists && findHasQuery
        case .clearTabs: status.enabled = canClear
        case .reader: status.enabled = readerAvailable
        case .reopenTab, .clearArchive: status.enabled = hasArchive
        case .resetSpacePins: status.enabled = hasPins
        case .addSplit: status.enabled = canAddSplit
        case .duplicateTab: status.enabled = selectedTab != nil
        case .copyURL, .copyExactURL, .copyMarkdown, .copyQuote: status.enabled = selectedTab?.canCopyPageLink == true
        case .resetPin, .replacePin: status.enabled = selectedTab?.pinned == true
        default:
            if BrowserCommand.splitPaneCommands.contains(command) {
                status.enabled = canControlSplit
            } else if let enabled = pageCommand(command, page: page) {
                status.enabled = enabled
            } else if [
                .find, .zoomIn, .zoomOut, .printPage, .savePage, .developerTools, .console, .inspectElements, .reload,
                .forceReload,
            ].contains(command) {
                status.enabled = page.exists
            }
        }
        return status
    }

    private func pageCommand(_ command: BrowserCommand, page: MenuPageState) -> Bool? {
        switch command {
        case .back: return page.canGoBack
        case .forward: return page.canGoForward
        case .stop: return page.loading
        case .resetZoom: return page.exists && abs(page.zoom - 1) > 0.001
        default: return nil
        }
    }
}

package enum BrowserEditorInput {
    package static func name(_ input: String) -> String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    package static func pinnedURL(_ input: String) -> URL? {
        guard let url = URL(string: name(input)), NavigationInput.isAllowed(url) else { return nil }
        return url
    }
}

package struct SpaceEditorDraft: Equatable {
    package var name: String
    package var symbol: String
    package var tint: String?
    package var theme: SpaceTheme
    package var trimmedName: String { BrowserEditorInput.name(name) }

    package init(
        name: String = "", symbol: String = "circle.fill", tint: String? = nil, theme: SpaceTheme = SpaceTheme()
    ) {
        self.name = name
        self.symbol = symbol
        self.tint = tint
        self.theme = theme
    }

    package func nameForCommit(fallback: String) -> String { trimmedName.isEmpty ? fallback : trimmedName }
}

extension AvenTab {
    package var canReplacePinnedURL: Bool { (pinnedURL ?? url) != url }

    package var assignableWebsiteHost: String? {
        WebsiteProfile.host(of: url).flatMap { WebsiteProfile.allowsAssignment(for: $0) ? $0 : nil }
    }
}

extension SpaceGradient {
    package func settingColorCount(_ count: Int) -> SpaceGradient {
        var value = self
        value.hasThirdColor = count == 3
        return value
    }
}
