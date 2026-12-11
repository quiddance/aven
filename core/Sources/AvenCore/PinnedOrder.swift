import Foundation

extension AvenSpace {
    public enum PinnedItem: Codable, Hashable, Sendable {
        case tab(UUID), folder(UUID)
    }

    package var defaultPinnedItems: [PinnedItem] {
        standaloneTabs.filter { $0.pinned && !$0.isEssential && $0.folderID == nil }.map { .tab($0.id) }
            + folders.map { .folder($0.id) }
    }

    package var pinnedItems: [PinnedItem] {
        let available = defaultPinnedItems
        guard let pinnedOrder else { return available }
        let valid = Set(available)
        let ordered = pinnedOrder.filter { valid.contains($0) }
        let included = Set(ordered)
        return ordered + available.filter { !included.contains($0) }
    }

    mutating func prunePinnedOrder() {
        guard pinnedOrder != nil else { return }
        let valid = Set(defaultPinnedItems)
        pinnedOrder?.removeAll { !valid.contains($0) }
    }

    package mutating func positionRootPin(_ id: UUID, before tab: UUID?, beforeFolder folder: UUID?) {
        var order = pinnedItems.filter { $0 != .tab(id) }
        let anchor = folder.map(PinnedItem.folder) ?? tab.map(PinnedItem.tab)
        order.insert(.tab(id), at: anchor.flatMap { order.firstIndex(of: $0) } ?? order.count)
        pinnedOrder = order
    }
}
