import AvenKit
import Foundation

struct TabDropLocation: Equatable {
    let placement: TabPlacement
    var before: UUID?
    var groupWith: UUID?
    var split: SidebarSplitDrop?
    var line: CGRect?
}

struct SidebarSplitDrop: Equatable {
    let anchor: UUID
    let ids: [UUID]
    let layout: SplitLayout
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

    var isArea: Bool { if case .area = self { true } else { false } }

    func hitFrame(_ frame: CGRect, in space: AvenSpace, moving: UUID?) -> CGRect {
        if case .area = self { return frame }
        var hit = frame.insetBy(dx: 0, dy: -1.5)
        guard case .tab(let id) = self else { return hit }
        if let folder = space.tabs.first(where: { $0.id == id })?.folderID,
            space.tabs.last(where: { $0.folderID == folder && $0.id != moving })?.id == id
        {
            // The gap below the final child still belongs to its folder.
            hit.size.height += 12
        }
        return hit
    }

    func location(
        in space: AvenSpace, moving: UUID, at point: CGPoint, frame: CGRect,
        allowSplit: Bool = false, groupPinned: Bool = true
    ) -> TabDropLocation? {
        func line(_ y: CGFloat, indent: CGFloat = 0) -> CGRect {
            CGRect(x: frame.minX + indent, y: y - 1, width: max(0, frame.width - indent), height: 2)
        }
        func members(_ placement: TabPlacement) -> [AvenTab] {
            let rows = placement == .tabs ? space.sidebarTabRows : space.standaloneTabs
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
        switch self {
        case .area(let placement):
            return TabDropLocation(placement: placement)
        case .end(let placement):
            return TabDropLocation(placement: placement, line: line(frame.midY))
        case .folderHeader(let id):
            guard space.folders.contains(where: { $0.id == id }) else { return nil }
            return TabDropLocation(
                placement: .folder(id), before: members(.folder(id)).first?.id,
                line: line(frame.maxY + 1.5, indent: 16))
        case .tab(let id):
            guard id != moving, let tab = space.tabs.first(where: { $0.id == id }) else { return nil }
            let group = space.split(containing: id)
            let placement: TabPlacement =
                group != nil
                ? .tabs
                : tab.folderID.map(TabPlacement.folder) ?? (tab.pinned ? .pins : .tabs)
            let fraction = (point.y - frame.minY) / max(1, frame.height)
            let insertionEdge = min(7, frame.height / 4)
            let centered = point.y > frame.minY + insertionEdge && point.y < frame.maxY - insertionEdge
            if centered && groupPinned && placement == .pins && !tab.isEssential {
                return TabDropLocation(
                    placement: placement, groupWith: id,
                    line: line(frame.maxY + 1.5, indent: 16))
            }
            if centered, allowSplit, frame.contains(point), space.split(containing: moving) == nil {
                var order = group?.tabIDs ?? [id]
                let count = order.count + 1
                if count <= SplitLayout.limit {
                    let fraction = (point.x - frame.minX) / frame.width
                    let slot = min(count - 1, Int(fraction * CGFloat(count)))
                    order.insert(moving, at: slot)
                    let layout = SplitLayout.automatic(tileCount: count)
                    return TabDropLocation(
                        placement: placement, split: SidebarSplitDrop(anchor: id, ids: order, layout: layout))
                }
            }
            if fraction < 0.5 {
                return TabDropLocation(placement: placement, before: id, line: line(frame.minY - 1.5))
            }
            let siblings = members(placement)
            let next = siblings.firstIndex(where: { $0.id == id }).flatMap { siblings.dropFirst($0 + 1).first?.id }
            return TabDropLocation(placement: placement, before: next, line: line(frame.maxY + 1.5))
        }
    }
}
