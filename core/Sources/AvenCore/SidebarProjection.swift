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
    package let connections: [UUID: Connection]

    package private(set) var roots: [AvenSpace.PinnedItem] = []
    package private(set) var depths: [TabStackItem: Int] = [:]
    package private(set) var nestedRoots = Set<UUID>()
    package private(set) var partialFolders = Set<UUID>()
    package private(set) var lastBranchPins = Set<UUID>()
    package private(set) var folderTabs: [UUID: [AvenTab]] = [:]

    package init(
        space: AvenSpace, manager: Bool, openTabIDs: Set<UUID> = [], disclosure: [UUID: Bool] = [:]
    ) {
        let rows = space.sidebarTabRows
        connections = Self.connections(in: rows)
        if manager || !space.pinsCollapsed {
            roots = space.pinnedItems
            let folders = Dictionary(space.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if !folders.isEmpty {
                for tab in space.standaloneTabs {
                    if let id = tab.folderID { folderTabs[id, default: []].append(tab) }
                }
            }
            let nested = space.nestedOrder != nil || space.folders.contains { $0.parentID != nil }
            let tree = nested ? FolderTree(space) : nil
            let byID =
                nested ? Dictionary(space.standaloneTabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) : [:]
            for item in roots {
                switch item {
                case .tab(let id): pins.append(.tab(id))
                case .folder(let id):
                    guard let folder = folders[id] else { continue }
                    if let tree,
                        tree.children[id]?.contains(where: {
                            if case .folder = $0 { return true }
                            return false
                        }) == true
                    {
                        nestedRoots.insert(id)
                        project(
                            id, tree: tree, tabs: byID, open: openTabIDs, disclosure: disclosure, depth: 0,
                            hidden: false)
                        continue
                    }
                    if let tree {
                        folderTabs[id] = tree.children[id]?.compactMap { item in
                            if case .tab(let key) = item { return byID[key] }
                            return nil
                        }
                    }
                    pins.append(.folder(id))
                    let members = folderTabs[id] ?? []
                    let visible = Self.visiblePins(
                        members, collapsed: disclosure[id] ?? folder.collapsed, open: openTabIDs)
                    pins += visible.map { .tab($0.id) }
                }
            }
            pins.append(.pinsEnd)
        }
        items = pins
        if !manager || space.tabs.contains(where: \.pinned) || !space.folders.isEmpty { items.append(.divider) }
        if !manager { items.append(.newTab) }
        regular = rows.map { .tab($0.id) }
        items += regular
    }

    /// A collapsed ancestor exposes the path to open pins, never closed siblings.
    private mutating func project(
        _ id: UUID, tree: FolderTree, tabs: [UUID: AvenTab], open: Set<UUID>,
        disclosure: [UUID: Bool], depth: Int, hidden: Bool
    ) {
        guard depth < FolderTree.maximumLevels, let folder = tree.folders[id] else { return }
        let start = pins.count
        pins.append(.folder(id))
        depths[.folder(id)] = depth
        let partial = hidden || (disclosure[id] ?? folder.collapsed)
        var descendants = [AvenTab]()
        for item in tree.children[id] ?? [] {
            switch item {
            case .tab(let tab):
                guard let member = tabs[tab] else { continue }
                descendants.append(member)
                if !partial || open.contains(tab) {
                    pins.append(.tab(tab))
                    depths[.tab(tab)] = depth + 1
                }
            case .folder(let child):
                project(
                    child, tree: tree, tabs: tabs, open: open, disclosure: disclosure, depth: depth + 1, hidden: partial
                )
                descendants += folderTabs[child] ?? []
            }
        }
        folderTabs[id] = descendants
        if case .tab(let tab) = pins.last, tabs[tab]?.folderID == id {
            lastBranchPins.insert(tab)
        }
        if partial && pins.count > start + 1 { partialFolders.insert(id) }
        if hidden && pins.count == start + 1 {
            pins.removeLast()
            depths[.folder(id)] = nil
        }
    }

    fileprivate static func visiblePins(_ tabs: [AvenTab], collapsed: Bool, open: Set<UUID>) -> [AvenTab] {
        collapsed ? tabs.filter { open.contains($0.id) } : tabs
    }
}

extension AvenSpace {
    public var sidebarTabIDs: [UUID] { sidebarTabIDs(openTabIDs: []) }

    package func sidebarFolderTabs(
        _ folder: AvenFolder, openTabIDs: Set<UUID>, collapsed: Bool? = nil
    ) -> [AvenTab] {
        var pins = standaloneTabs.filter { $0.folderID == folder.id }
        if nestedOrder != nil {
            let byID = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            pins = (FolderTree(self).children[folder.id] ?? []).compactMap {
                if case .tab(let id) = $0 { return byID[id] }
                return nil
            }
        }
        return SidebarRows.visiblePins(pins, collapsed: collapsed ?? folder.collapsed, open: openTabIDs)
    }

    package func sidebarTabIDs(openTabIDs: Set<UUID>) -> [UUID] {
        let essentials = standaloneTabs.filter(\.isEssential).map(\.id)
        let rows = SidebarRows(space: self, manager: false, openTabIDs: openTabIDs).items.compactMap { item -> UUID? in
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

    package func splitDrop(moving: UUID, beside anchor: UUID, at position: Int) -> SidebarSplitDrop? {
        guard moving != anchor, split(containing: moving) == nil,
            tabs.contains(where: { $0.id == moving }), tabs.contains(where: { $0.id == anchor })
        else { return nil }
        var ids = split(containing: anchor)?.tabIDs ?? [anchor]
        guard ids.count < SplitLayout.limit, (0...ids.count).contains(position) else { return nil }
        ids.insert(moving, at: position)
        return SidebarSplitDrop(anchor: anchor, ids: ids, layout: .automatic(tileCount: ids.count))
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
