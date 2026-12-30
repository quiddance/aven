import AppKit

enum FindInkError: Error {
    case invalidBitmap
    case missingColor
}

// Only the synthetic Find panel is sampled. Record logical points from its top left.
// Regions isolate the known fixture text and controls. They are not layout assertions.
@MainActor
func findInk(_ view: NSView, panel: CGRect) throws -> [String: [CGFloat]] {
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: panel),
        bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0, panel.width > 0, panel.height > 0
    else { throw FindInkError.invalidBitmap }
    view.cacheDisplay(in: panel, to: bitmap)
    let sx = CGFloat(bitmap.pixelsWide) / panel.width
    let sy = CGFloat(bitmap.pixelsHigh) / panel.height
    func red(_ x: Int, _ y: Int) throws -> CGFloat {
        guard let value = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent else {
            throw FindInkError.missingColor
        }
        return value
    }
    let background = try red(bitmap.pixelsWide / 2, Int(4 * sy))
    let width = panel.width
    let regions: [(String, CGFloat, CGFloat)] = [
        ("magnifier", 6, 33), ("query", 33, width - 162), ("count", width - 162, width - 108),
        ("previous", width - 102, width - 78), ("next", width - 69, width - 45), ("close", width - 36, width - 12),
    ]
    var result = ["inkScale": [sx, sy], "backgroundRed": [background]]
    var touches: [CGFloat] = []
    for (name, left, right) in regions {
        let region = CGRect(x: left, y: 6, width: right - left, height: 28)
        result[name + "Region"] = [left, 6, right - left, 28]
        var ink = CGRect.null
        var edge = false
        for y in Int(region.minY * sy)..<Int(region.maxY * sy) {
            for x in Int(left * sx)..<Int(right * sx) {
                guard abs(try red(x, y) - background) > 0.1 else { continue }
                let pixel = CGRect(x: CGFloat(x) / sx, y: CGFloat(y) / sy, width: 1 / sx, height: 1 / sy)
                ink = ink.union(pixel)
                if pixel.minX <= left || pixel.maxX >= right || pixel.minY <= region.minY || pixel.maxY >= region.maxY {
                    edge = true
                }
            }
        }
        touches.append(edge ? 1 : 0)
        result[name + "Ink"] = ink.isNull ? [] : [ink.minX, ink.minY, ink.width, ink.height]
    }
    result["inkTouchesEdge"] = touches
    return result
}
