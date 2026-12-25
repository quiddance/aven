import AvenKit
import Foundation

struct TabDropLocation: Equatable {
    let placement: TabPlacement
    var before: UUID?
    var beforeFolder: UUID?
    var groupWith: UUID?
    var split: SidebarSplitDrop?
    var line: CGRect?
}

enum TabDropTarget: Equatable {
    case area(TabPlacement), end(TabPlacement), tab(UUID), folderHeader(UUID)

    var priority: Int {
        switch self {
        case .area: 0
        case .end: 1
        case .tab, .folderHeader: 2
        }
    }

    func showsHighlight(insertionFrame: CGRect?) -> Bool {
        switch self {
        case .area: true
        case .folderHeader: insertionFrame == nil
        case .tab, .end: false
        }
    }

    static func lastFolderPin(in tabs: [AvenTab], collapsed: Bool, openTabIDs: Set<UUID>) -> UUID? {
        collapsed ? tabs.last(where: { openTabIDs.contains($0.id) })?.id : tabs.last?.id
    }

    func hitFrame(_ frame: CGRect, lastFolderPin: UUID? = nil) -> CGRect {
        if case .area = self { return frame }
        var hit = frame.insetBy(dx: 0, dy: -1.5)
        if case .tab(let id) = self, id == lastFolderPin {
            // Keep the outer boundary reachable even when the final child is the retained source.
            hit.size.height += 12
        }
        return hit
    }

    func location(
        in space: AvenSpace, moving: UUID, at point: CGPoint, frame: CGRect,
        allowSplit: Bool = false, groupPinned: Bool = true, excluding: Set<UUID> = [], openTabIDs: Set<UUID> = []
    ) -> TabDropLocation? {
        func line(_ y: CGFloat, indent: CGFloat = 0) -> CGRect {
            CGRect(x: frame.minX + indent, y: y - 1, width: max(0, frame.width - indent), height: 2)
        }
        func root(before item: AvenSpace.PinnedItem?, y: CGFloat, indent: CGFloat = 0) -> TabDropLocation {
            var result = TabDropLocation(placement: .pins, line: line(y, indent: indent))
            switch item {
            case .tab(let id): result.before = id
            case .folder(let id): result.beforeFolder = id
            case nil: break
            }
            return result
        }
        func next(after item: AvenSpace.PinnedItem) -> AvenSpace.PinnedItem? {
            let order = space.pinnedItems.filter {
                if case .tab(let id) = $0 { return id != moving && !excluding.contains(id) }
                return true
            }
            return order.firstIndex(of: item).flatMap { order.dropFirst($0 + 1).first }
        }
        func nested(_ parent: UUID, after item: AvenSpace.PinnedItem?, y: CGFloat?, indent: CGFloat = 0)
            -> TabDropLocation
        {
            let children = FolderTree(space).children[parent] ?? []
            let start = item.flatMap { children.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            let anchor = children.dropFirst(start).first {
                if case .tab(let id) = $0 { return id != moving && !excluding.contains(id) }
                return true
            }
            var result = TabDropLocation(placement: .folder(parent), line: y.map { line($0, indent: indent) })
            switch anchor {
            case .folder(let id): result.beforeFolder = id
            case .tab(let id): result.before = id
            case nil: break
            }
            return result
        }
        switch self {
        case .area(let placement):
            return TabDropLocation(placement: placement)
        case .end(let placement):
            return TabDropLocation(placement: placement, line: line(frame.midY))
        case .folderHeader(let id):
            guard let folder = space.folders.first(where: { $0.id == id }) else { return nil }
            let edge = min(7, frame.height / 4)
            if point.y < frame.minY + edge {
                if let parent = folder.parentID {
                    return TabDropLocation(placement: .folder(parent), beforeFolder: id, line: line(frame.minY - 1.5))
                }
                return root(before: .folder(id), y: frame.minY - 1.5)
            }
            let atBottom = point.y > frame.maxY - edge
            if atBottom {
                let projection = SidebarRows(space: space, manager: true, openTabIDs: openTabIDs)
                if let index = projection.pins.firstIndex(of: .folder(id)),
                    let nextItem = projection.pins.dropFirst(index + 1).first,
                    (projection.depths[nextItem] ?? 0) <= (projection.depths[.folder(id)] ?? 0),
                    space.sidebarFolderTabs(folder, openTabIDs: openTabIDs).isEmpty
                {
                    if let parent = folder.parentID {
                        return nested(parent, after: .folder(id), y: frame.maxY + 1.5)
                    }
                    return root(before: next(after: .folder(id)), y: frame.maxY + 1.5)
                }
            }
            return nested(id, after: nil, y: atBottom ? frame.maxY + 1.5 : nil, indent: 16)
        case .tab(let id):
            guard let tab = space.tabs.first(where: { $0.id == id }) else { return nil }
            if let folder = tab.folderID, point.y > frame.maxY + 1.5,
                let owner = space.folders.first(where: { $0.id == folder })
            {
                let projection = SidebarRows(space: space, manager: true, openTabIDs: openTabIDs)
                if projection.lastBranchPins.contains(id) {
                    let indent: CGFloat = (projection.depths[.tab(id)] ?? 0) > 6 ? 0 : -16
                    if let parent = owner.parentID {
                        return nested(parent, after: .folder(folder), y: frame.maxY + 1.5, indent: indent)
                    }
                    return root(before: next(after: .folder(folder)), y: frame.maxY + 1.5, indent: indent)
                }
                if owner.parentID == nil, !projection.nestedRoots.contains(folder),
                    space.sidebarFolderTabs(owner, openTabIDs: openTabIDs).last?.id == id
                {
                    return root(before: next(after: .folder(folder)), y: frame.maxY + 1.5, indent: -16)
                }
            }
            guard id != moving, !excluding.contains(id) else { return nil }
            let placement = space.dropPlacement(for: tab)
            let fraction = (point.y - frame.minY) / max(1, frame.height)
            let insertionEdge = min(7, frame.height / 4)
            let centered = point.y > frame.minY + insertionEdge && point.y < frame.maxY - insertionEdge
            if centered && groupPinned && placement == .pins && !tab.isEssential {
                return TabDropLocation(
                    placement: placement, groupWith: id,
                    line: line(frame.maxY + 1.5, indent: 16))
            }
            if centered, allowSplit, frame.contains(point),
                let split = space.splitDrop(
                    moving: moving, beside: id, fraction: Double((point.x - frame.minX) / frame.width))
            {
                return TabDropLocation(placement: placement, split: split)
            }
            if fraction < 0.5 {
                return TabDropLocation(placement: placement, before: id, line: line(frame.minY - 1.5))
            }
            if placement == .pins {
                return root(before: next(after: .tab(id)), y: frame.maxY + 1.5)
            }
            if case .folder(let parent) = placement {
                return nested(parent, after: .tab(id), y: frame.maxY + 1.5)
            }
            let siblings = space.dropMembers(in: placement, excluding: moving).filter { !excluding.contains($0.id) }
            let next = siblings.firstIndex(where: { $0.id == id }).flatMap { siblings.dropFirst($0 + 1).first?.id }
            return TabDropLocation(placement: placement, before: next, line: line(frame.maxY + 1.5))
        }
    }
}
