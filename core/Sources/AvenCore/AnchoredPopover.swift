import Foundation

/// A host submits eligible anchors in presentation order. Equal priority
/// goes to the last one. Ownership and native event capture stay in the host.
package struct AnchoredPopover {
    package enum Edge: Int32 { case leading, trailing, top, bottom }
    package static let margin: CGFloat = 12
    private static let gap: CGFloat = 8

    private let hover: Bool
    private let priority: Int

    package init(hover: Bool, priority: Int = 0) {
        self.hover = hover
        self.priority = priority > 0 ? 2 : (hover ? 0 : 1)
    }

    package var consumesOutsidePress: Bool { !hover }

    package func takesPrecedence(over current: Self?) -> Bool {
        guard let current else { return true }
        return priority >= current.priority
    }

    package static func handlesEscape(composing: Bool) -> Bool {
        !composing
    }

    package static func frame(size: CGSize, anchor: CGRect, edge: Edge, in available: CGRect) -> CGRect {
        let size = CGSize(width: min(size.width, available.width), height: min(size.height, available.height))
        let left = anchor.minX - available.minX - gap
        let right = available.maxX - anchor.maxX - gap
        let above = anchor.minY - available.minY - gap
        let below = available.maxY - anchor.maxY - gap
        var x = anchor.midX - size.width / 2
        var y = anchor.midY - size.height / 2
        switch edge {
        case .trailing:
            x = right < size.width && left > right ? anchor.minX - gap - size.width : anchor.maxX + gap
        case .leading:
            x = left < size.width && right > left ? anchor.maxX + gap : anchor.minX - gap - size.width
        case .bottom:
            y = below < size.height && above > below ? anchor.minY - gap - size.height : anchor.maxY + gap
        case .top:
            y = above < size.height && below > above ? anchor.maxY + gap : anchor.minY - gap - size.height
        }
        return CGRect(
            x: max(available.minX, min(x, available.maxX - size.width)),
            y: max(available.minY, min(y, available.maxY - size.height)),
            width: size.width, height: size.height)
    }
}
