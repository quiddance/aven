import AppKit

/// Terminal diagnostic on a disposable mounted panel. No samples enter the paired manifest.
@MainActor
enum GapCheck {
    static func run(
        host: NSView, panel: NSView, crop: CGRect, buttons: [NSButton], composite: URL, report: URL
    ) throws {
        guard let window = host.window, window.backingScaleFactor == 1,
            host.isFlipped, let layer = host.layer, layer.bounds == host.bounds,
            let container = host.superview, let row = buttons.first?.superview,
            row.isDescendant(of: host), buttons.allSatisfy({ $0.superview === row })
        else { throw Issue.state }
        let width = Int(crop.width)
        let height = Int(crop.height)
        let frames = buttons.map { $0.convert($0.bounds, to: host) }.sorted { $0.minX < $1.minX }
        let points = [width - 74, width - 41].flatMap { x in [(x, 19), (x, 20)] }
        guard frames.count == 3 else { throw Issue.state }
        for (index, x) in [width - 74, width - 41].enumerated() {
            guard frames[index].maxX <= CGFloat(x), CGFloat(x + 1) <= frames[index + 1].minX else { throw Issue.image }
        }

        func geometry(_ view: NSView) -> [CGFloat] {
            let rect = view.convert(view.bounds, to: host)
            return [rect.minX, rect.minY, rect.width, rect.height]
        }
        func inspect(_ view: NSView) -> [String: Any] {
            var details: [String: Any] = [
                "frame": geometry(view), "opaque": view.isOpaque, "alpha": view.alphaValue, "hidden": view.isHidden,
                "row": view === row, "button": view is NSButton, "children": view.subviews.map(inspect),
            ]
            if let backing = view.layer {
                details["layerOpacity"] = backing.opacity
                details["layerOpaque"] = backing.isOpaque
                if let color = backing.backgroundColor {
                    details["backgroundAlpha"] = color.alpha
                    details["backgroundSpace"] = color.colorSpace?.name as String? ?? "unnamed"
                    details["backgroundComponents"] = color.components ?? []
                }
            }
            return details
        }

        func checkGeometry() throws {
            guard window.isKeyWindow, NSApp.isActive, host.window === window,
                host.convert(host.bounds, to: panel) == crop,
                container.convert(container.bounds, to: panel) == crop,
                buttons.map({ $0.convert($0.bounds, to: host) }).sorted(by: { $0.minX < $1.minX }) == frames
            else { throw Issue.state }
        }

        // The layer tree is rendered without SwiftUI ancestors onto transparent premultiplied sRGB.
        func subtree(requireContent: Bool) throws -> [String: Any] {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                let data = context.data?.assumingMemoryBound(to: UInt8.self)
            else { throw Issue.image }
            context.clear(layer.bounds)
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            layer.render(in: context)
            context.flush()
            let bytes = Data(bytes: data, count: width * height * 4)
            let alpha = stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] != 0 }
            guard !requireContent || !alpha.isEmpty else { throw Issue.image }
            return [
                "nonzeroAlphaPixels": alpha.count, "rgbaPremultiplied": samples(bytes), "sha256": sha256(bytes),
            ]
        }

        func samples(_ bytes: Data) -> [[UInt8]] {
            points.map { x, y in
                let i = 4 * (y * width + x)
                return Array(bytes[i..<(i + 4)])
            }
        }

        var bitmapSpaces = [String]()
        func compositeSamples() throws -> [[UInt8]] {
            panel.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try checkGeometry()
            guard let bitmap = panel.bitmapImageRepForCachingDisplay(in: crop),
                bitmap.pixelsWide == width, bitmap.pixelsHigh == height
            else { throw Issue.image }
            panel.cacheDisplay(in: crop, to: bitmap)
            bitmapSpaces.append(bitmap.colorSpace.localizedName ?? "unknown")
            return try points.map { x, y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { throw Issue.image }
                return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map {
                    UInt8((min(1, max(0, $0)) * 255).rounded())
                }
            }
        }

        try checkGeometry()
        let bytes = try Data(contentsOf: composite)
        guard bytes.count == width * height * 4 else { throw Issue.image }
        var result: [String: Any] = [
            "revision": sourceRevision, "width": width, "height": height, "points": points.map { [$0.0, $0.1] },
            "views": inspect(host), "windowSpace": window.colorSpace?.localizedName ?? "unknown",
            "fullSHA256": sha256(bytes), "fullRGBA": samples(bytes), "fullLayer": try subtree(requireContent: true),
        ]
        guard try compositeSamples() == samples(bytes) else { throw Issue.image }

        // These are visibility controls on the same tree, not new empty Eidos applications.
        let children = row.subviews.filter { !$0.isHidden }
        defer {
            host.isHidden = false
            for child in children { child.isHidden = false }
        }
        for child in children { child.isHidden = true }
        result["rowChildrenHiddenRGBA"] = try compositeSamples()
        guard !host.isHidden, children.allSatisfy(\.isHidden) else { throw Issue.state }
        result["rowChildrenHiddenLayer"] = try subtree(requireContent: false)
        host.isHidden = true
        result["hostHiddenRGBA"] = try compositeSamples()
        guard host.isHidden, !container.isHiddenOrHasHiddenAncestor else { throw Issue.state }
        result["compositeBitmapSpaces"] = bitmapSpaces
        try record(result, to: report)
    }
}
