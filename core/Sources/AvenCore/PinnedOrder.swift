import Foundation

extension AvenSpace {
    public enum PinnedItem: Codable, Hashable, Sendable {
        case tab(UUID), folder(UUID)
    }

    // A split temporarily replaces a pin's sidebar row, not its saved membership.
    var rootPinMembers: [PinnedItem] {
        tabs.filter { $0.pinned && !$0.isEssential && $0.folderID == nil }.map { .tab($0.id) }
            + folders.filter { $0.parentID == nil }.map { .folder($0.id) }
    }

    package var defaultPinnedItems: [PinnedItem] {
        visibleRoots(rootPinMembers)
    }

    private func visibleRoots(_ items: [PinnedItem]) -> [PinnedItem] {
        guard !splits.isEmpty else { return items }
        let panes = Set(splits.flatMap(\.tabIDs))
        return items.filter {
            if case .tab(let id) = $0 { return !panes.contains(id) }
            return true
        }
    }

    package var pinnedItems: [PinnedItem] { visibleRoots(orderedRootItems) }

    var orderedRootItems: [PinnedItem] {
        let available = rootPinMembers
        guard let pinnedOrder else { return available }
        let valid = Set(available)
        let ordered = pinnedOrder.filter { valid.contains($0) }
        let included = Set(ordered)
        return ordered + available.filter { !included.contains($0) }
    }

    mutating func prunePinnedOrder() {
        if nestedOrder != nil {
            let valid = Set(defaultNestedItems)
            nestedOrder?.removeAll { !valid.contains($0) }
            if nestedOrder?.isEmpty == true { nestedOrder = nil }
        }
        guard pinnedOrder != nil else { return }
        let valid = Set(rootPinMembers)
        pinnedOrder?.removeAll { !valid.contains($0) }
    }

    package mutating func positionRootPin(_ id: UUID, before tab: UUID?, beforeFolder folder: UUID?) {
        var order = orderedRootItems.filter { $0 != .tab(id) }
        let anchor = folder.map(PinnedItem.folder) ?? tab.map(PinnedItem.tab)
        order.insert(.tab(id), at: anchor.flatMap { order.firstIndex(of: $0) } ?? order.count)
        pinnedOrder = order
    }
}
