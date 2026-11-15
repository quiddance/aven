import Foundation

package enum WorkspaceNavigationShortcut {
    case tab(UUID?), space(UUID, focus: Bool), unavailable, unhandled
}

extension Workspace {
    package func navigationShortcut(_ command: BrowserCommand, selectedTab: UUID?) -> WorkspaceNavigationShortcut {
        guard let current = spaceIndex(selectedSpaceID) else { return .unavailable }
        if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) {
            return spaces.indices.contains(index) ? .space(spaces[index].id, focus: false) : .unavailable
        }
        let space = spaces[current]
        if let index = BrowserCommand.numberedTabs.firstIndex(of: command) {
            let ids = space.sidebarTabIDs
            return .tab(ids.indices.contains(index) ? ids[index] : nil)
        }
        switch command {
        case .nextTab, .previousTab:
            let ids = space.sidebarTabIDs
            guard !ids.isEmpty else { return .unavailable }
            let forward = command == .nextTab
            let current =
                (space.activeSplit?.anchor ?? selectedTab).flatMap { ids.firstIndex(of: $0) }
                ?? (forward ? -1 : 0)
            return .tab(ids[(current + (forward ? 1 : -1) + ids.count) % ids.count])
        case .lastTab:
            return .tab(space.sidebarTabIDs.last)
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
        index = ids.isEmpty ? 0 : (index + (backward ? -1 : 1) + ids.count) % ids.count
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
