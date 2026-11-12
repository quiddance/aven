import AvenKit
import Foundation

struct SplitDropPreview: Equatable {
    let ids: [UUID]
    let layout: SplitLayout
    let frame: CGRect
}

extension SplitLayout {
    func frames(in bounds: CGRect, gap: CGFloat = 6) -> [CGRect] {
        func cells(_ columns: Int, _ rows: Int) -> [CGRect] {
            let width = max(0, (bounds.width - CGFloat(columns - 1) * gap) / CGFloat(columns))
            let height = max(0, (bounds.height - CGFloat(rows - 1) * gap) / CGFloat(rows))
            return (0..<(columns * rows)).map { index in
                CGRect(
                    x: bounds.minX + CGFloat(index % columns) * (width + gap),
                    y: bounds.minY + CGFloat(index / columns) * (height + gap),
                    width: width, height: height)
            }
        }
        switch self {
        case .sideBySide: return cells(2, 1)
        case .stacked: return cells(1, 2)
        case .columns: return cells(3, 1)
        case .grid: return cells(2, 2)
        case .leadingColumn, .trailingColumn, .topRow, .bottomRow:
            let square = cells(2, 2)
            switch self {
            case .leadingColumn: return [square[0].union(square[2]), square[1], square[3]]
            case .trailingColumn: return [square[0], square[2], square[1].union(square[3])]
            case .topRow: return [square[0].union(square[1]), square[2], square[3]]
            default: return [square[0], square[1], square[2].union(square[3])]
            }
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
        moving: UUID, at point: CGPoint, in bounds: CGRect, ids: [UUID], layout: SplitLayout?
    ) -> SplitDropPreview? {
        guard bounds.width > 0, bounds.height > 0, bounds.contains(point), !ids.isEmpty else { return nil }
        let x = (point.x - bounds.minX) / bounds.width
        let y = (point.y - bounds.minY) / bounds.height
        let row = Int(y * 3)
        let column = Int(x * 3)
        let existing = ids.firstIndex(of: moving)
        let count = ids.count + (existing == nil ? 1 : 0)
        let destination = SplitLayout.dropPlacement(tileCount: count, row: row, column: column)
        let next = destination?.layout ?? (count == SplitLayout.limit ? .grid : layout ?? .sideBySide)
        guard next.tileCount == count else { return nil }
        let frames = next.frames(in: bounds)
        let target = destination?.slot ?? nearestFrame(to: point, in: frames)
        if let index = existing {
            guard let layout else { return nil }
            let ordered = next.orderByMovingPane(in: ids, from: index, to: target, fromLayout: layout)
            return SplitDropPreview(ids: ordered, layout: next, frame: frames[target])
        }
        let old = layout?.frames(in: bounds) ?? [bounds]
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
