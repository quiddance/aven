import Foundation

package struct EssentialsLayout: Equatable {
    package let ids: [UUID]
    package let width: CGFloat
    package init(ids: [UUID], width: CGFloat) {
        self.ids = ids
        self.width = width
    }

    package static let spacing: CGFloat = 8
    package static let tileHeight: CGFloat = 52
    package var columns: Int { min(4, max(1, ids.count)) }
    package var rows: Int { max(1, (ids.count + columns - 1) / columns) }
    package var tileWidth: CGFloat { max(0, (width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)) }
    package var height: CGFloat {
        ids.isEmpty ? 48 : CGFloat(rows) * Self.tileHeight + CGFloat(rows - 1) * Self.spacing
    }

    package func position(_ index: Int) -> CGPoint {
        CGPoint(
            x: CGFloat(index % columns) * (tileWidth + Self.spacing),
            y: CGFloat(index / columns) * (Self.tileHeight + Self.spacing))
    }
    package func preview(_ id: UUID, at point: CGPoint) -> Self? {
        var result = ids.filter { $0 != id }
        guard result.count < AvenSpace.essentialsLimit else { return nil }
        // New Essentials fill the next slot; existing ones can be reordered under the pointer.
        var index = result.count
        if ids.contains(id) {
            let column = min(columns - 1, max(0, Int(floor(point.x / max(1, tileWidth + Self.spacing)))))
            let row = max(0, Int(floor(point.y / (Self.tileHeight + Self.spacing))))
            index = min(result.count, row * columns + column)
        }
        result.insert(id, at: index)
        return Self(ids: result, width: width)
    }
    package func next(after id: UUID) -> UUID? {
        ids.firstIndex(of: id).flatMap { ids.dropFirst($0 + 1).first }
    }
}
