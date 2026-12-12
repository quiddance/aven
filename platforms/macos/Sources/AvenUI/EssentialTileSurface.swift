import AppKit
import SwiftUI

@MainActor
enum EssentialIconColors {
    private final class Palette: NSObject {
        let colors: [NSColor]
        init(_ colors: [NSColor]) { self.colors = colors }
    }
    private static let cache: NSCache<NSObject, Palette> = {
        let cache = NSCache<NSObject, Palette>()
        cache.countLimit = 128
        return cache
    }()

    static func colors(icon: String?, image: NSImage?, data: Data?) -> [NSColor] {
        let key: NSObject
        if let icon {
            key = icon as NSString
        } else if let image {
            key = image
        } else if let data {
            key = data as NSData
        } else {
            return []
        }
        if let cached = cache.object(forKey: key) { return cached.colors }
        let source: NSImage?
        if let icon {
            source = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                (icon as NSString).draw(in: rect, withAttributes: [.font: NSFont.systemFont(ofSize: 26)])
                return true
            }
        } else {
            source = image ?? data.flatMap(NSImage.init(data:))
        }
        let colors = source.map(sample) ?? []
        cache.setObject(Palette(colors), forKey: key)
        return colors
    }

    static func sample(_ image: NSImage) -> [NSColor] {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                )
            else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return true
        }
        guard drawn else { return [] }
        var buckets = [(weight: CGFloat, red: CGFloat, green: CGFloat, blue: CGFloat)](
            repeating: (0, 0, 0, 0), count: 12)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = CGFloat(pixels[index + 3]) / 255
            guard alpha > 0.15 else { continue }
            let red = min(1, CGFloat(pixels[index]) / 255 / alpha)
            let green = min(1, CGFloat(pixels[index + 1]) / 255 / alpha)
            let blue = min(1, CGFloat(pixels[index + 2]) / 255 / alpha)
            let color = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
            // Ignore neutral icon backplates instead of washing the accent toward white or black.
            guard color.saturationComponent > 0.25, color.brightnessComponent > 0.2 else { continue }
            let bucket = Int((color.hueComponent * 12).rounded()) % 12
            let weight = alpha * color.saturationComponent
            buckets[bucket].weight += weight
            buckets[bucket].red += red * weight
            buckets[bucket].green += green * weight
            buckets[bucket].blue += blue * weight
        }
        let total = buckets.reduce(CGFloat.zero) { $0 + $1.weight }
        return buckets.enumerated().filter { $0.element.weight > max(1, total * 0.12) }
            .sorted {
                $0.element.weight == $1.element.weight ? $0.offset < $1.offset : $0.element.weight > $1.element.weight
            }.prefix(4).sorted { $0.offset < $1.offset }.map { _, value in
                NSColor(
                    srgbRed: value.red / value.weight, green: value.green / value.weight,
                    blue: value.blue / value.weight, alpha: 1)
            }
    }
}

struct EssentialTileSurface: View {
    let selected: Bool
    let hovered: Bool
    var grouped = false
    let colors: [NSColor]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var accent: LinearGradient {
        let adapted = colors.map { color in
            Color(
                nsColor: NSColor(
                    calibratedHue: color.hueComponent, saturation: min(color.saturationComponent, 0.72),
                    brightness: scheme == .dark ? 0.95 : 0.56, alpha: 1))
        }
        return LinearGradient(
            colors: adapted.isEmpty ? [.primary, .primary] : adapted,
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        shape.fill(.primary.opacity(selected ? 0.16 : grouped ? 0 : hovered ? 0.17 : 0.10))
            .overlay {
                if selected {
                    shape.fill(accent.opacity(colors.isEmpty ? 0 : scheme == .dark ? 0.20 : 0.12))
                    shape.strokeBorder(
                        contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(accent),
                        lineWidth: contrast == .increased ? 3 : 2)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
