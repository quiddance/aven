import Foundation

public enum SplitLayout: String, Codable, CaseIterable, Sendable {
    case sideBySide, stacked, columns, leadingColumn, trailingColumn, topRow, bottomRow, grid

    public static let limit = 4

    public var tileCount: Int {
        switch self {
        case .sideBySide, .stacked: 2
        case .columns, .leadingColumn, .trailingColumn, .topRow, .bottomRow: 3
        case .grid: 4
        }
    }

    public static func dropPlacement(tileCount: Int, row: Int, column: Int) -> (layout: Self, slot: Int)? {
        switch (tileCount, row, column) {
        case (2, 0, _): (.stacked, 0)
        case (2, 2, _): (.stacked, 1)
        case (2, 1, 0): (.sideBySide, 0)
        case (2, 1, 2): (.sideBySide, 1)
        case (3, 0, 1): (.topRow, 0)
        case (3, 2, 1): (.bottomRow, 2)
        case (3, 1, 0): (.leadingColumn, 0)
        case (3, 1, 2): (.trailingColumn, 2)
        case (3, 1, 1): (.columns, 1)
        case (3, _, 0): (.columns, 0)
        case (3, _, 2): (.columns, 2)
        default: nil
        }
    }

    public func orderByMovingPane(in ids: [UUID], from source: Int, to target: Int, fromLayout: Self) -> [UUID] {
        var order = ids
        if self == fromLayout {
            order.swapAt(source, target)
        } else {
            let pane = order.remove(at: source)
            order.insert(pane, at: target)
        }
        return order
    }

    package static func dropConfiguration(
        moving: UUID, in ids: [UUID], layout: Self?, row: Int, column: Int
    ) -> (layout: Self, slot: Int?, existing: Int?)? {
        let existing = ids.firstIndex(of: moving)
        let count = ids.count + (existing == nil ? 1 : 0)
        let destination = dropPlacement(tileCount: count, row: row, column: column)
        let next = destination?.layout ?? (count == limit ? .grid : layout ?? .sideBySide)
        guard next.tileCount == count else { return nil }
        return (next, destination?.slot, existing)
    }

    package var clockwiseSlots: [Int] {
        switch self {
        case .sideBySide, .stacked: [1, 0]
        case .columns, .leadingColumn, .bottomRow: [2, 0, 1]
        case .trailingColumn, .topRow: [1, 2, 0]
        case .grid: [2, 0, 3, 1]
        }
    }

    public static func automatic(tileCount: Int, viewport: CGSize? = nil) -> Self {
        let wide = viewport.map { $0.width >= $0.height } ?? true
        switch tileCount {
        case 2: return wide ? .sideBySide : .stacked
        case 3:
            guard let viewport, viewport.width < max(900, viewport.height * 1.3) else { return .columns }
            return wide ? .leadingColumn : .topRow
        default: return .grid
        }
    }
}

public struct AvenSplit: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var tabIDs: [UUID]
    public var layout: SplitLayout
    public var anchor: UUID
    public var sizing: SplitSizing?

    public init(id: UUID = UUID(), tabIDs: [UUID], layout: SplitLayout, anchor: UUID, sizing: SplitSizing? = nil) {
        self.id = id
        self.tabIDs = tabIDs
        self.layout = layout
        self.anchor = anchor
        self.sizing = sizing
    }
}

extension AvenSpace {
    public func split(containing id: UUID) -> AvenSplit? {
        splits.first { $0.tabIDs.contains(id) }
    }

    public var standaloneTabs: [AvenTab] {
        tabs.filter { split(containing: $0.id) == nil }
    }

    public var sidebarTabRows: [AvenTab] {
        tabs.filter { tab in
            if let split = split(containing: tab.id) { return split.anchor == tab.id }
            return !tab.pinned
        }
    }

    public var activeSplit: AvenSplit? { selectedTabID.flatMap { split(containing: $0) } }
    public var splitTabIDs: [UUID]? { activeSplit?.tabIDs }
    public var splitLayout: SplitLayout? { activeSplit?.layout }

    package mutating func setSplit(_ ids: [UUID], layout: SplitLayout, beside anchor: UUID? = nil) {
        guard let first = ids.first else { return }
        let existing =
            anchor.map { split(containing: $0) }
            ?? activeSplit.flatMap { split in split.tabIDs.contains(where: ids.contains) ? split : nil }
        for id in ids { _ = removeSplitTab(id) }
        let fallback = anchor.flatMap { ids.contains($0) ? $0 : nil } ?? first
        let position = existing.flatMap { ids.contains($0.anchor) ? $0.anchor : nil } ?? fallback
        let sizing = existing.flatMap { $0.layout == layout && Set($0.tabIDs) == Set(ids) ? $0.sizing : nil }
        splits.append(
            AvenSplit(id: existing?.id ?? UUID(), tabIDs: ids, layout: layout, anchor: position, sizing: sizing))
    }

    package mutating func removeSplitTab(_ id: UUID) -> UUID? {
        guard let index = splits.firstIndex(where: { $0.tabIDs.contains(id) }) else { return nil }
        let remaining = splits[index].tabIDs.filter { $0 != id }
        if remaining.count >= 2 {
            splits[index].tabIDs = remaining
            splits[index].layout = .automatic(tileCount: remaining.count)
            splits[index].sizing = nil
            if splits[index].anchor == id { splits[index].anchor = remaining[0] }
        } else {
            splits.remove(at: index)
        }
        return remaining.first
    }

    package mutating func replaceSplitTab(_ id: UUID, with replacement: UUID) {
        guard let group = splits.firstIndex(where: { $0.tabIDs.contains(id) }),
            let index = splits[group].tabIDs.firstIndex(of: id)
        else { return }
        splits[group].tabIDs[index] = replacement
        if splits[group].anchor == id { splits[group].anchor = replacement }
    }
}
