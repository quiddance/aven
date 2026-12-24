import Foundation

package enum CaptureGeometry {
    package enum Gesture: Equatable {
        case click(CGPoint)
        case drag(CGRect, canCapture: Bool)
    }

    package static func isUnitPoint(_ point: CGPoint) -> Bool {
        (0...1).contains(point.x) && (0...1).contains(point.y)
    }

    package static func isUnitRect(_ rect: CGRect) -> Bool {
        isUnitPoint(rect.origin) && rect.size.width > 0 && rect.size.height > 0
            && rect.maxX <= 1 && rect.maxY <= 1 && rect.maxX > rect.origin.x && rect.maxY > rect.origin.y
    }

    private static func clamped(_ point: CGPoint, in size: CGSize) -> CGPoint? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
            point.x.isFinite, point.y.isFinite
        else { return nil }
        return CGPoint(x: min(size.width, max(0, point.x)), y: min(size.height, max(0, point.y)))
    }

    package static func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint? {
        guard let point = clamped(point, in: size) else { return nil }
        return CGPoint(x: point.x / size.width, y: point.y / size.height)
    }

    // Measure movement in local points before clipping. Once a drag starts,
    // returning to its origin must never turn it into an element click.
    package static func gesture(from start: CGPoint, to end: CGPoint, in size: CGSize, dragging: Bool) -> Gesture? {
        guard let a = clamped(start, in: size), let b = clamped(end, in: size) else { return nil }
        guard dragging || hypot(end.x - start.x, end.y - start.y) >= 4 else {
            return .click(CGPoint(x: b.x / size.width, y: b.y / size.height))
        }
        let width = abs(a.x - b.x)
        let height = abs(a.y - b.y)
        let rect = CGRect(
            x: min(a.x, b.x) / size.width, y: min(a.y, b.y) / size.height,
            width: width / size.width, height: height / size.height)
        return .drag(rect, canCapture: width >= 2 && height >= 2 && isUnitRect(rect))
    }
}
