import AvenKit
import Foundation

struct SplitDropPreview: Equatable {
    let ids: [UUID]
    let layout: SplitLayout
    let frame: CGRect
    var sizing: SplitSizing? = nil
}

extension SplitLayout {
    func frames(in bounds: CGRect, gap: CGFloat = 6, sizing: SplitSizing? = nil) -> [CGRect] {
        let sizes = sizing.flatMap { $0.isValid(for: self) ? $0 : nil } ?? .defaults(for: self)
        func divide(_ rect: CGRect, across: Bool, fraction: Double) -> [CGRect] {
            let length = max(0, (across ? rect.width : rect.height) - gap)
            let first = length * fraction
            if across {
                return [
                    CGRect(x: rect.minX, y: rect.minY, width: first, height: rect.height),
                    CGRect(x: rect.minX + first + gap, y: rect.minY, width: length - first, height: rect.height),
                ]
            }
            return [
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: first),
                CGRect(x: rect.minX, y: rect.minY + first + gap, width: rect.width, height: length - first),
            ]
        }
        switch self {
        case .sideBySide, .stacked:
            return divide(bounds, across: self == .sideBySide, fraction: sizes.primary)
        case .columns:
            let width = max(0, bounds.width - gap * 2)
            let cuts = [0, sizes.primary, sizes.secondary, 1]
            return (0..<3).map { index in
                CGRect(
                    x: bounds.minX + width * cuts[index] + CGFloat(index) * gap, y: bounds.minY,
                    width: width * (cuts[index + 1] - cuts[index]), height: bounds.height)
            }
        case .leadingColumn, .trailingColumn:
            let columns = divide(bounds, across: true, fraction: sizes.primary)
            let pair = divide(columns[self == .leadingColumn ? 1 : 0], across: false, fraction: sizes.secondary)
            return self == .leadingColumn ? [columns[0], pair[0], pair[1]] : [pair[0], pair[1], columns[1]]
        case .topRow, .bottomRow:
            let rows = divide(bounds, across: false, fraction: sizes.primary)
            let pair = divide(rows[self == .topRow ? 1 : 0], across: true, fraction: sizes.secondary)
            return self == .topRow ? [rows[0], pair[0], pair[1]] : [pair[0], pair[1], rows[1]]
        case .grid:
            if sizes.gridAxis == .columns {
                let columns = divide(bounds, across: true, fraction: sizes.primary)
                let left = divide(columns[0], across: false, fraction: sizes.secondary)
                let right = divide(columns[1], across: false, fraction: sizes.tertiary)
                return [left[0], right[0], left[1], right[1]]
            }
            let rows = divide(bounds, across: false, fraction: sizes.primary)
            let top = divide(rows[0], across: true, fraction: sizes.secondary)
            let bottom = divide(rows[1], across: true, fraction: sizes.tertiary)
            return top + bottom
        }
    }

    var title: String {
        switch self {
        case .sideBySide: "Side by Side"
        case .stacked: "Stacked"
        case .columns: "Three Columns"
        case .leadingColumn: "Tall Tile on Left"
        case .trailingColumn: "Tall Tile on Right"
        case .topRow: "Wide Tile on Top"
        case .bottomRow: "Wide Tile on Bottom"
        case .grid: "Four Tiles"
        }
    }
}

enum SplitGeometry {
    static func preview(
        moving: UUID, at point: CGPoint, in bounds: CGRect, ids: [UUID], layout: SplitLayout?,
        sizing: SplitSizing? = nil
    ) -> SplitDropPreview? {
        guard bounds.width > 0, bounds.height > 0, bounds.contains(point), !ids.isEmpty else { return nil }
        let x = (point.x - bounds.minX) / bounds.width
        let y = (point.y - bounds.minY) / bounds.height
        guard
            let plan = SplitLayout.dropConfiguration(
                moving: moving, in: ids, layout: layout, row: Int(y * 3), column: Int(x * 3))
        else { return nil }
        let next = plan.layout
        let nextSizing = next == layout && plan.existing != nil ? sizing : nil
        let frames = next.frames(in: bounds, sizing: nextSizing)
        let target = plan.slot ?? nearestFrame(to: point, in: frames)
        if let index = plan.existing {
            guard let layout else { return nil }
            let ordered = next.orderByMovingPane(in: ids, from: index, to: target, fromLayout: layout)
            return SplitDropPreview(ids: ordered, layout: next, frame: frames[target], sizing: nextSizing)
        }
        let old = layout?.frames(in: bounds, sizing: sizing) ?? [bounds]
        var free = frames.indices.filter { $0 != target }
        var ordered = Array(repeating: moving, count: frames.count)
        for (id, frame) in zip(ids, old) {
            let slot = nearestFrame(to: CGPoint(x: frame.midX, y: frame.midY), in: free.map { frames[$0] })
            ordered[free.remove(at: slot)] = id
        }
        return SplitDropPreview(ids: ordered, layout: next, frame: frames[target])
    }

    private static func nearestFrame(to point: CGPoint, in frames: [CGRect]) -> Int {
        if let contains = frames.firstIndex(where: { $0.contains(point) }) { return contains }
        func distance(_ frame: CGRect) -> CGFloat {
            hypot(point.x - frame.midX, point.y - frame.midY)
        }
        return frames.indices.min { distance(frames[$0]) < distance(frames[$1]) } ?? 0
    }
}
