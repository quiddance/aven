// Build PNG renditions from Aven's Fold masters for Chromium's fixed-size resource slots.
import AppKit

let source = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let ivory = NSImage(contentsOf: source.appendingPathComponent("ivory.png")),
    let mark = NSImage(contentsOf: source.appendingPathComponent("white-transparent-smooth.png"))
else { exit(1) }

func render(_ name: String, width: Int, height: Int, draw: (NSRect) -> Void) throws {
    guard
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { exit(1) }
    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    context.cgContext.clear(bounds)
    draw(bounds)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: output.appendingPathComponent("\(name).png"))
}

for size in [16, 24, 32, 64, 128, 256, 800] {
    try render("icon-\(size)", width: size, height: size) { ivory.draw(in: $0) }
}

try render("tray", width: 22, height: 22) { bounds in
    mark.draw(in: bounds.insetBy(dx: -3, dy: -3))
    NSColor.black.setFill()
    bounds.fill(using: .sourceIn)
}

for scale in [1, 2] {
    for (width, height) in [(97, 22), (171, 32)] {
        for dark in [false, true] {
            let style = dark ? "dark" : "light"
            try render("name-\(height)-\(scale)-\(style)", width: width * scale, height: height * scale) { bounds in
                let side = bounds.height
                let label = NSAttributedString(
                    string: "Aven",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: side * 0.76, weight: .semibold),
                        .foregroundColor: dark ? NSColor.white : NSColor(white: 0.14, alpha: 1),
                    ])
                let start = (bounds.width - side * 1.12 - label.size().width) / 2
                ivory.draw(in: NSRect(x: start, y: 0, width: side, height: side))
                label.draw(at: NSPoint(x: start + side * 1.12, y: (side - label.size().height) / 2))
            }
        }
    }
}

// Small Finder sizes need the complete folder. Larger slots are composited on the system folder at runtime.
for size in [16, 32, 128, 512] {
    try render("folder-\(size)", width: size, height: size == 16 ? 15 : size) { bounds in
        let side = bounds.width
        if size <= 32 {
            NSColor(srgbRed: 0.19, green: 0.53, blue: 0.82, alpha: 1).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 0, y: side * 0.5, width: side * 0.46, height: side * 0.38),
                xRadius: side * 0.09, yRadius: side * 0.09
            ).fill()
            NSColor(srgbRed: 0.35, green: 0.72, blue: 0.99, alpha: 1).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 0, y: side * 0.06, width: side, height: side * 0.69),
                xRadius: side * 0.1, yRadius: side * 0.1
            ).fill()
        }
        mark.draw(in: bounds.offsetBy(dx: 0, dy: -side * 0.075))
    }
}
