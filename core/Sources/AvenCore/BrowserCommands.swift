import Foundation

extension BrowserCommand {
    package func pageLink(_ address: URL, title originalTitle: String) -> (text: String, confirmation: String)? {
        let url = address.absoluteString
        switch self {
        case .copyURL:
            let clean = PageLink.clean(address)
            return (clean, clean == url ? "Link copied" : "Clean link copied")
        case .copyExactURL: return (url, "Exact URL copied")
        case .copyQuote: return ("> \(originalTitle)\n\(url)", "Link copied as quote")
        case .copyMarkdown:
            let title = originalTitle.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
                of: "[", with: "\\["
            ).replacingOccurrences(of: "]", with: "\\]")
            let markdownURL = url.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
            return ("[\(title)](\(markdownURL))", "Link copied as Markdown")
        default: return nil
        }
    }
}

public struct BrowserCommandContext {
    let selectedTab: UUID?
    let commandBarOpen: Bool
    let library: LibrarySection?
    let findOpen: Bool
    let canAddSplit: Bool
    let canControlSplit: Bool
    let hasLivePage: Bool

    public init(
        selectedTab: UUID?, commandBarOpen: Bool = false, library: LibrarySection? = nil, findOpen: Bool = false,
        canAddSplit: Bool = false, canControlSplit: Bool = false, hasLivePage: Bool = false
    ) {
        self.selectedTab = selectedTab
        self.commandBarOpen = commandBarOpen
        self.library = library
        self.findOpen = findOpen
        self.canAddSplit = canAddSplit
        self.canControlSplit = canControlSplit
        self.hasLivePage = hasLivePage
    }
}

public enum BrowserCommandIntent: Equatable {
    case none, persist
    case selectTab(UUID), selectSpace(UUID, focus: Bool)
    case openCommandBar(edit: Bool, split: Bool), dismissCommandBar
    case editor(BrowserCommand), closeSelectedTab, restoreArchive(UUID)
    case tabAction(BrowserCommand, UUID), clearTabs(UUID), resetPins([UUID])
    case recentTabs(backward: Bool), toggleSidebar, library(LibrarySection?), settings
    case navigate(String), openProfileURL(URL, UUID), reader, pasteAsTab
    case moveSplit(row: Int, column: Int), rotateSplit([UUID], SplitLayout, focus: UUID), closeSplit
    case pageAction(BrowserCommand), find(forward: Bool, next: Bool, focus: Bool), toggleDeveloperMode(UUID)
}

extension AvenSpace {
    package var pinResetIDs: [UUID] { tabs.filter(\.pinned).map(\.id) }
    package var hasPins: Bool { tabs.contains(where: \.pinned) }
}

extension Workspace {
    package func commandIntent(
        _ command: BrowserCommand, context: BrowserCommandContext, isPrivate: Bool, openTabIDs: Set<UUID> = []
    ) -> BrowserCommandIntent {
        guard (!isPrivate || !command.requiresRegularWorkspace), let index = spaceIndex(selectedSpaceID)
        else { return .none }
        switch navigationShortcut(command, selectedTab: context.selectedTab, openTabIDs: openTabIDs) {
        case .tab(let id): return id.map(BrowserCommandIntent.selectTab) ?? .none
        case .space(let id, let focus): return .selectSpace(id, focus: focus)
        case .unavailable: return .none
        case .unhandled: break
        }
        let space = spaces[index]
        let tab = context.selectedTab.flatMap { id in space.tabs.first { $0.id == id } }
        switch command {
        case .newTab, .openLocation:
            return context.commandBarOpen
                ? .dismissCommandBar : .openCommandBar(edit: command == .openLocation, split: false)
        case .closeTab: return .closeSelectedTab
        case .reopenTab: return archivedTabs?.last.map { .restoreArchive($0.id) } ?? .none
        case .newFolder, .newSpace, .newProfile, .editSpace: return .editor(command)
        case .spaceTheme, .spaceIcon: return .editor(.editSpace)
        case .resetPin:
            guard let tab, tab.pinned else { return .none }
            return .tabAction(command, tab.id)
        case .pinTab, .duplicateTab, .muteTab, .replacePin, .copyURL, .copyExactURL, .copyMarkdown, .copyQuote:
            return tab.map { .tabAction(command, $0.id) } ?? .none
        case .clearTabs: return .clearTabs(space.id)
        case .resetSpacePins: return .resetPins(space.pinResetIDs)
        case .clearArchive: return .persist
        case .recentTab, .previousRecentTab: return .recentTabs(backward: command == .previousRecentTab)
        case .sidebar: return .toggleSidebar
        case .library: return .library(context.library == nil ? .downloads : nil)
        case .downloads: return .library(context.library == .downloads ? nil : .downloads)
        case .media: return .library(context.library == .media ? nil : .media)
        case .spaces: return .library(.spaces)
        case .archive: return .library(.archived)
        case .history: return .navigate("chrome://history")
        case .settings: return .settings
        case .newDocument:
            let preferences = profiles.first { $0.id == space.profileID }?.preferences ?? ProfilePreferences()
            return URL(string: preferences.newDocument).map { .openProfileURL($0, space.profileID) } ?? .none
        case .viewSource:
            if context.hasLivePage { return .pageAction(command) }
            guard let url = tab?.url, ["https", "http", "file"].contains(url.scheme ?? "") else { return .none }
            return .navigate("view-source:" + url.absoluteString)
        case .reader: return .reader
        case .pasteAsTab: return .pasteAsTab
        case .addSplit: return context.canAddSplit ? .openCommandBar(edit: false, split: true) : .none
        case .moveSplitLeft: return .moveSplit(row: 1, column: 0)
        case .moveSplitRight: return .moveSplit(row: 1, column: 2)
        case .moveSplitUp: return .moveSplit(row: 0, column: 1)
        case .moveSplitDown: return .moveSplit(row: 2, column: 1)
        case .rotateSplits:
            guard context.canControlSplit, let split = space.activeSplit, let focus = space.selectedTabID
            else { return .none }
            return .rotateSplit(split.layout.clockwiseSlots.map { split.tabIDs[$0] }, split.layout, focus: focus)
        case .closeSplit: return context.canControlSplit ? .closeSplit : .none
        case .find, .findNext, .findPrevious:
            return .find(
                forward: command != .findPrevious, next: context.findOpen && command != .find, focus: command == .find)
        case .developerMode: return tab.map { .toggleDeveloperMode($0.id) } ?? .none
        case .back, .forward, .reload, .stop, .forceReload, .zoomIn, .zoomOut, .resetZoom, .printPage, .savePage,
            .developerTools, .console, .inspectElements:
            return .pageAction(command)
        default: return .none
        }
    }
}

package enum WorkspaceNavigationShortcut {
    case tab(UUID?), space(UUID, focus: Bool), unavailable, unhandled
}

extension Workspace {
    package func navigationShortcut(
        _ command: BrowserCommand, selectedTab: UUID?, openTabIDs: Set<UUID> = []
    ) -> WorkspaceNavigationShortcut {
        guard let current = spaceIndex(selectedSpaceID) else { return .unavailable }
        if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) {
            return spaces.indices.contains(index) ? .space(spaces[index].id, focus: false) : .unavailable
        }
        let space = spaces[current]
        if let index = BrowserCommand.numberedTabs.firstIndex(of: command) {
            let ids = space.sidebarTabIDs(openTabIDs: openTabIDs)
            return .tab(ids.indices.contains(index) ? ids[index] : nil)
        }
        switch command {
        case .nextTab, .previousTab:
            let ids = space.sidebarTabIDs(openTabIDs: openTabIDs)
            guard !ids.isEmpty else { return .unavailable }
            let forward = command == .nextTab
            let current =
                (space.activeSplit?.anchor ?? selectedTab).flatMap { ids.firstIndex(of: $0) }
                ?? (forward ? -1 : 0)
            return .tab(ids[(current + (forward ? 1 : -1) + ids.count) % ids.count])
        case .lastTab:
            return .tab(space.sidebarTabIDs(openTabIDs: openTabIDs).last)
        case .nextSpace, .previousSpace:
            let index = (current + (command == .nextSpace ? 1 : -1) + spaces.count) % spaces.count
            return .space(spaces[index].id, focus: true)
        default:
            return .unhandled
        }
    }
}

package struct RecentTabs {
    package private(set) var ids: [UUID]
    package private(set) var index: Int

    package init(ids: [UUID] = [], index: Int = 0) {
        self.ids = ids
        self.index = index
    }

    /// Build the fixed ring once per modifier hold. Keep the current and
    /// previous tab at the front so repeated taps alternate between them.
    package static func switcher(
        in workspace: Workspace, selected: UUID?, previous: UUID? = nil, preferences: TabSwitcherPreferences,
        openTabIDs: Set<UUID>
    ) -> RecentTabs {
        let spaces = workspace.spaces.filter {
            preferences.scope == .allSpaces || $0.id == workspace.selectedSpaceID
        }
        let tabs = spaces.flatMap(\.tabs)
        let current = selected.flatMap { id in tabs.contains { $0.id == id } ? id : nil }
        let last =
            previous.flatMap { id in id != current && tabs.contains { $0.id == id } ? id : nil }
            ?? tabs.lazy.filter { $0.id != current && $0.lastVisitedAt != nil }
            .max { ($0.lastVisitedAt ?? .distantPast) < ($1.lastVisitedAt ?? .distantPast) }?.id
        var ids = [current, last].compactMap { $0 }
        let eligible = Set(tabs.map(\.id))
        for space in spaces {
            for id in space.sidebarTabIDs(openTabIDs: openTabIDs) where eligible.contains(id) && !ids.contains(id) {
                ids.append(id)
                if ids.count == preferences.count.rawValue { break }
            }
            if ids.count == preferences.count.rawValue { break }
        }
        return RecentTabs(ids: ids)
    }

    package mutating func step(backward: Bool) {
        index = ids.isEmpty ? 0 : (index + (backward ? -1 : 1) + ids.count) % ids.count
    }

    package mutating func advance(in workspace: Workspace, selected: UUID?, backward: Bool) {
        if ids.isEmpty {
            let selected = selected.flatMap { workspace.tabLocation($0) == nil ? nil : $0 }
            let tabs = workspace.spaces.flatMap(\.tabs).enumerated().sorted {
                let first = $0.element.lastVisitedAt ?? .distantPast
                let second = $1.element.lastVisitedAt ?? .distantPast
                return first == second ? $0.offset < $1.offset : first > second
            }.map(\.element.id)
            ids = selected.map { id in [id] + tabs.filter { $0 != id } } ?? tabs
            index = selected == nil && !backward ? -1 : 0
        } else {
            discardMissing(in: workspace)
        }
        step(backward: backward)
    }

    package func choice(_ selected: UUID?, in workspace: Workspace) -> UUID? {
        let id = selected ?? (ids.indices.contains(index) ? ids[index] : nil)
        return id.flatMap { ids.contains($0) && workspace.tabLocation($0) != nil ? $0 : nil }
    }

    package mutating func discardMissing(in workspace: Workspace) {
        let live = Set(workspace.spaces.flatMap { $0.tabs.map(\.id) })
        let removedBefore = ids.prefix(index).filter { !live.contains($0) }.count
        ids.removeAll { !live.contains($0) }
        index = max(0, min(index - removedBefore, ids.count - 1))
    }

    package mutating func remove(_ id: UUID) -> Bool {
        guard let removed = ids.firstIndex(of: id) else { return false }
        ids.remove(at: removed)
        index = max(0, min(index - (removed < index ? 1 : 0), ids.count - 1))
        return true
    }
}

package enum FeatureDismissal {
    case screenshot, recentTabs, commandBar, library, find, reader, none

    package static func resolve(
        screenshot: Bool, recentTabs: Bool, commandBar: Bool, library: Bool, find: Bool, reader: Bool
    ) -> Self {
        if screenshot { return .screenshot }
        if recentTabs { return .recentTabs }
        if commandBar { return .commandBar }
        if library { return .library }
        if find { return .find }
        if reader { return .reader }
        return .none
    }
}

package enum FindAction {
    case stop, search(text: String, forward: Bool, next: Bool)

    package init(query: String, forward: Bool, next: Bool) {
        self = query.isEmpty ? .stop : .search(text: query, forward: forward, next: next)
    }
}

package struct ReaderSource<PageID: Equatable>: Equatable {
    package let page: PageID
    package let url: URL

    package init?(page: PageID, url: URL?, loading: Bool, browsing: Bool) {
        guard browsing, !loading, let url, let scheme = url.scheme, ["http", "https"].contains(scheme) else {
            return nil
        }
        self.page = page
        self.url = url
    }
}

package struct ReaderRequest<PageID: Equatable>: Equatable {
    package let source: ReaderSource<PageID>
    private let generation = UUID()

    package init(source: ReaderSource<PageID>) { self.source = source }

    package func matches(_ request: Self?, source: ReaderSource<PageID>?) -> Bool {
        request == self && source == self.source
    }
}
