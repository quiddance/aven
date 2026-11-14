import Foundation

package enum TabStackItem: Hashable {
    case tab(UUID), folder(UUID), pinsEnd, divider, newTab
}

public enum TabPlacement: Equatable, Sendable {
    case essentials, pins, folder(UUID), tabs
}

package struct SidebarRows {
    package private(set) var items: [TabStackItem] = []
    package private(set) var pins: [TabStackItem] = []
    package private(set) var regular: [TabStackItem] = []

    package init(space: AvenSpace, manager: Bool) {
        let standalone = space.standaloneTabs
        if manager || !space.pinsCollapsed {
            pins = standalone.filter { $0.pinned && !$0.isEssential && $0.folderID == nil }.map { .tab($0.id) }
            pins.append(.pinsEnd)
            for folder in space.folders {
                pins.append(.folder(folder.id))
                if !folder.collapsed { pins += standalone.filter { $0.folderID == folder.id }.map { .tab($0.id) } }
            }
        }
        items = pins
        if !manager || space.tabs.contains(where: \.pinned) || !space.folders.isEmpty { items.append(.divider) }
        if !manager { items.append(.newTab) }
        regular = space.sidebarTabRows.map { .tab($0.id) }
        items += regular
    }

    package static func distance(after tab: UUID?, to item: TabStackItem, in items: [TabStackItem]) -> Int? {
        guard let tab, let source = items.firstIndex(of: .tab(tab)),
            let destination = items.firstIndex(of: item), destination > source
        else { return nil }
        return destination - source - 1
    }
}

extension AvenSpace {
    public var sidebarTabIDs: [UUID] {
        let essentials = standaloneTabs.filter(\.isEssential).map(\.id)
        let rows = SidebarRows(space: self, manager: false).items.compactMap { item -> UUID? in
            if case .tab(let id) = item { return id }
            return nil
        }
        return essentials + rows
    }

    public var visibleTabIDs: [UUID] {
        splitTabIDs ?? selectedTabID.map { [$0] } ?? []
    }

    package func dropMembers(in placement: TabPlacement, excluding moving: UUID?) -> [AvenTab] {
        let rows = placement == .tabs ? sidebarTabRows : standaloneTabs
        return rows.filter { tab in
            guard tab.id != moving else { return false }
            switch placement {
            case .essentials: return tab.isEssential
            case .pins: return tab.pinned && !tab.isEssential && tab.folderID == nil
            case .folder(let id): return tab.folderID == id
            case .tabs: return true
            }
        }
    }

    package func dropPlacement(for tab: AvenTab) -> TabPlacement {
        if split(containing: tab.id) != nil { return .tabs }
        return tab.folderID.map(TabPlacement.folder) ?? (tab.pinned ? .pins : .tabs)
    }

    package func splitDrop(moving: UUID, beside anchor: UUID, fraction: Double) -> SidebarSplitDrop? {
        guard split(containing: moving) == nil else { return nil }
        var ids = split(containing: anchor)?.tabIDs ?? [anchor]
        let count = ids.count + 1
        guard count <= SplitLayout.limit else { return nil }
        ids.insert(moving, at: min(count - 1, Int(fraction * Double(count))))
        return SidebarSplitDrop(anchor: anchor, ids: ids, layout: .automatic(tileCount: count))
    }
}

package struct SidebarSplitDrop: Equatable {
    package let anchor: UUID
    package let ids: [UUID]
    package let layout: SplitLayout

    package init(anchor: UUID, ids: [UUID], layout: SplitLayout) {
        self.anchor = anchor
        self.ids = ids
        self.layout = layout
    }
}

extension Workspace {
    public func archiveMatches(_ query: String) -> [ArchivedTab] {
        (archivedTabs ?? []).reversed().filter {
            query.isEmpty || $0.tab.displayTitle.localizedCaseInsensitiveContains(query)
                || $0.tab.url.absoluteString.localizedCaseInsensitiveContains(query)
        }
    }
}
