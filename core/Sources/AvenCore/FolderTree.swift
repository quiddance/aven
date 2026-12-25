import Foundation

/// Membership lives on the individual records. Ordering never confers membership.
package struct FolderTree {
    package static let maximumLevels = 32
    package let folders: [UUID: AvenFolder]
    package let children: [UUID: [AvenSpace.PinnedItem]]

    package init(pathsIn space: AvenSpace) {
        folders = Dictionary(space.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        children = [:]
    }

    package init(_ space: AvenSpace, includingSplitPins: Bool = false) {
        folders = Dictionary(space.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tabs = includingSplitPins ? space.tabs : space.standaloneTabs
        let members = Dictionary(
            tabs.compactMap { tab in tab.folderID.map { (tab.id, $0) } },
            uniquingKeysWith: { first, _ in first })
        var groups = [UUID: [AvenSpace.PinnedItem]]()
        for item in space.orderedNestedItems {
            let parent: UUID?
            switch item {
            case .folder(let id): parent = folders[id]?.parentID
            case .tab(let id): parent = members[id]
            }
            if let parent { groups[parent, default: []].append(item) }
        }
        for tab in tabs where tab.liveItem != nil {
            if let parent = tab.folderID { groups[parent, default: []].append(.tab(tab.id)) }
        }
        children = groups
    }

    package func path(to id: UUID) -> [AvenFolder]? {
        var next: UUID? = id
        var path = [AvenFolder]()
        while let key = next {
            guard path.count < Self.maximumLevels, let folder = folders[key] else { return nil }
            path.append(folder)
            next = folder.parentID
        }
        return path.reversed()
    }

    package func label(_ id: UUID) -> String {
        path(to: id)?.map(\.name).joined(separator: " › ") ?? ""
    }

    package func canContain(_ parent: UUID?) -> Bool {
        guard let parent else { return true }
        guard let path = path(to: parent) else { return false }
        return path.count < Self.maximumLevels && path.last?.live == nil
    }

    /// Compute once per menu, including the height of the entire moving branch.
    package func destinations(for id: UUID) -> Set<UUID> {
        guard let source = folders[id], source.live == nil, let start = path(to: id) else { return [] }
        var height = 1
        var depths = [UUID: Int]()
        for folder in folders.values {
            guard let path = path(to: folder.id) else { return [] }
            if path.contains(where: { $0.id == id }) {
                height = max(height, path.count - start.count + 1)
            } else if folder.live == nil, folder.id != source.parentID {
                depths[folder.id] = path.count
            }
        }
        return Set(depths.compactMap { key, value in value + height <= Self.maximumLevels ? key : nil })
    }
}

extension AvenSpace {
    var defaultNestedItems: [PinnedItem] {
        tabs.filter { $0.folderID != nil && $0.liveItem == nil }.map { .tab($0.id) }
            + folders.filter { $0.parentID != nil }.map { .folder($0.id) }
    }

    var orderedNestedItems: [PinnedItem] {
        let available = defaultNestedItems
        guard let nestedOrder else { return available }
        let valid = Set(available)
        var seen = Set<PinnedItem>()
        return (nestedOrder + available).filter { valid.contains($0) && seen.insert($0).inserted }
    }

    var hasValidFolderTree: Bool {
        if let nestedOrder {
            let items = Set(nestedOrder)
            guard items.count == nestedOrder.count, items.isSubset(of: Set(defaultNestedItems)) else { return false }
        }
        guard folders.contains(where: { $0.parentID != nil }) else { return true }
        let tree = FolderTree(pathsIn: self)
        return folders.allSatisfy { folder in
            guard let parent = folder.parentID else { return true }
            return folder.live == nil && tree.folders[parent]?.live == nil && tree.path(to: folder.id) != nil
        }
    }

    package func folderLabel(_ id: UUID) -> String { FolderTree(pathsIn: self).label(id) }

    mutating func positionNested(_ item: PinnedItem, before anchor: PinnedItem?) {
        guard nestedOrder != nil || anchor != nil || folders.contains(where: { $0.parentID != nil }) else { return }
        var order = orderedNestedItems
        guard let current = order.firstIndex(of: item) else { return }
        order.remove(at: current)
        order.insert(item, at: anchor.flatMap { order.firstIndex(of: $0) } ?? order.count)
        nestedOrder = order
    }

    mutating func dissolveFolder(_ id: UUID) -> Bool {
        guard let folder = folders.first(where: { $0.id == id }), folder.live == nil else { return false }
        let parent = folder.parentID
        let order = parent == nil ? orderedRootItems : orderedNestedItems
        let children = FolderTree(self, includingSplitPins: true).children[id] ?? []
        let moved = Set(children)
        let promoted = order.filter { !moved.contains($0) }.flatMap { $0 == .folder(id) ? children : [$0] }
        folders = folders.filter { $0.id != id }.map { child in
            var child = child
            if child.parentID == id { child.parentID = parent }
            return child
        }
        tabs = tabs.map { tab in
            var tab = tab
            if tab.folderID == id { tab.folderID = parent }
            return tab
        }
        if parent == nil { pinnedOrder = promoted } else { nestedOrder = promoted }
        return true
    }
}

extension Workspace {
    package mutating func createFolder(
        name: String, parent: UUID?, inSpace id: UUID, isPrivate: Bool
    ) -> UUID? {
        let name = BrowserEditorInput.name(name)
        guard !isPrivate, !name.isEmpty, let index = spaceIndex(id),
            FolderTree(pathsIn: spaces[index]).canContain(parent)
        else { return nil }
        var folder = AvenFolder(name: name)
        folder.parentID = parent
        let first = parent.flatMap { FolderTree(spaces[index]).children[$0]?.first }
        spaces[index].folders.append(folder)
        if let parent {
            // Start inline editing directly below the header, even in a long branch.
            if let first { spaces[index].positionNested(.folder(folder.id), before: first) }
            spaces[index].revealFolder(parent)
        }
        return folder.id
    }

    package mutating func moveFolder(_ id: UUID, under parent: UUID?, inSpace spaceID: UUID, isPrivate: Bool) -> Bool {
        guard !isPrivate, let index = spaceIndex(spaceID),
            let position = spaces[index].folders.firstIndex(where: { $0.id == id }),
            spaces[index].folders[position].live == nil, spaces[index].folders[position].parentID != parent
        else { return false }
        var space = spaces[index]
        if let parent, !FolderTree(pathsIn: space).destinations(for: id).contains(parent) { return false }
        space.folders[position].parentID = parent
        if let parent {
            space.positionNested(.folder(id), before: nil)
            space.revealFolder(parent)
        } else {
            space.pinnedOrder = space.orderedRootItems.filter { $0 != .folder(id) } + [.folder(id)]
        }
        spaces[index] = space
        return true
    }
}

extension AvenSpace {
    mutating func revealFolder(_ id: UUID) {
        let ancestors = Set(FolderTree(pathsIn: self).path(to: id)?.map(\.id) ?? [])
        pinsCollapsed = false
        for index in folders.indices where ancestors.contains(folders[index].id) && folders[index].collapsed {
            folders[index].collapsed = false
        }
    }
}

extension AvenSpace {
    /// Export creates independent, ordinary snapshots, never another provider subscription.
    mutating func importFolderTree(from source: AvenSpace) -> Bool {
        let root = AvenFolder(name: source.name)
        var ids = [UUID: UUID]()
        for folder in source.folders { ids[folder.id] = UUID() }
        let copies = source.folders.map { original in
            var copy = original
            copy.id = ids[original.id] ?? UUID()
            copy.parentID = original.parentID.flatMap { ids[$0] } ?? root.id
            copy.live = nil
            return copy
        }
        var tabIDs = [UUID: UUID]()
        let pins = source.tabs.filter { $0.folioID == nil }.map { tab in
            var copy = AvenTab(url: tab.pinnedURL ?? tab.url, title: tab.displayTitle, pinned: true)
            copy.customTitle = tab.activeCustomTitle
            copy.icon = tab.icon
            copy.faviconData = tab.faviconData
            copy.folderID = tab.folderID.flatMap { ids[$0] } ?? root.id
            tabIDs[tab.id] = copy.id
            return copy
        }
        let essentials = source.standaloneTabs.filter(\.isEssential).map { PinnedItem.tab($0.id) }
        let trailing = source.sidebarTabRows.flatMap { tab in
            (source.split(containing: tab.id)?.tabIDs ?? [tab.id]).map(PinnedItem.tab)
        }
        let items = essentials + source.pinnedItems + source.orderedNestedItems + trailing
        var seen = Set<PinnedItem>()
        let order = items.compactMap { item -> PinnedItem? in
            guard seen.insert(item).inserted else { return nil }
            return switch item {
            case .tab(let id): tabIDs[id].map(PinnedItem.tab)
            case .folder(let id): ids[id].map(PinnedItem.folder)
            }
        }
        folders += [root] + copies
        tabs += pins
        if !order.isEmpty { nestedOrder = (nestedOrder ?? []) + order }
        return true
    }
}

extension AvenSpace {
    package struct FolderMove {
        package let parent: UUID?
    }

    package func pinIndentation(_ id: UUID, indent: Bool) -> FolderMove? {
        guard let tab = standaloneTabs.first(where: { $0.id == id }), tab.pinned, !tab.isEssential,
            tab.liveItem == nil
        else { return nil }
        let tree = FolderTree(self)
        if !indent {
            guard let parent = tab.folderID, let folder = tree.folders[parent] else { return nil }
            return FolderMove(parent: folder.parentID)
        }
        let siblings = tab.folderID.map { tree.children[$0] ?? [] } ?? pinnedItems
        guard let index = siblings.firstIndex(of: .tab(id)) else { return nil }
        for case .folder(let target) in siblings[..<index].reversed() where tree.folders[target]?.live == nil {
            return FolderMove(parent: target)
        }
        return nil
    }

    package func folderIndentation(_ id: UUID, indent: Bool) -> FolderMove? {
        let tree = FolderTree(self)
        guard let folder = tree.folders[id], folder.live == nil else { return nil }
        if !indent {
            guard let parent = folder.parentID else { return nil }
            return FolderMove(parent: tree.folders[parent]?.parentID)
        }
        let siblings = folder.parentID.map { tree.children[$0] ?? [] } ?? pinnedItems
        guard let index = siblings.firstIndex(of: .folder(id)) else { return nil }
        let allowed = tree.destinations(for: id)
        for case .folder(let target) in siblings[..<index].reversed() where allowed.contains(target) {
            return FolderMove(parent: target)
        }
        return nil
    }
}
