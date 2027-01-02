import AppKit
import AvenKit
import SwiftUI

// Synthetic controls only. Never publish these crops as comparison frames.
private final class PlainSubclass: NSImageView {}
private final class ImageCell: NSImageCell {}
private final class CellSubclass: NSImageView {
    override class var cellClass: AnyClass? {
        get { ImageCell.self }
        set {}
    }
}

private enum Mode: String, CaseIterable {
    case swift, separate, together, subclass, cell, previous, next, close, none
    case text, attributed, context, fill, hosted, opaquetext, opaquecontext
    case reference, combined, distinct
}

private struct Glyph {
    let name: String
    let x: CGFloat
    var opacity: CGFloat { x == 12 ? 0.8 : 1 }
    static let all = [
        Glyph(name: "magnifyingglass", x: 12), Glyph(name: "chevron.up", x: 262),
        Glyph(name: "chevron.down", x: 295), Glyph(name: "xmark", x: 328),
    ]
}

private struct Images: NSViewRepresentable {
    let mode: Mode
    let indices: [Int]

    func makeNSView(context: Context) -> NSView {
        let parent = NSView()
        if mode == .combined {
            parent.addSubview(Count.Drawing(frame: CGRect(x: 0, y: 0, width: 360, height: 40)))
        }
        for index in indices {
            let glyph = Glyph.all[index]
            let container = NSView(frame: CGRect(x: glyph.x, y: 12, width: 16, height: 16))
            container.alphaValue = glyph.opacity
            let image: NSImageView
            switch mode {
            case .subclass: image = PlainSubclass()
            case .cell, .combined: image = CellSubclass()
            default: image = NSImageView()
            }
            image.frame = container.bounds
            image.image = AvenIcon.image(glyph.name, size: 16)
            image.imageScaling = .scaleProportionallyUpOrDown
            image.contentTintColor = .labelColor
            container.addSubview(image)
            parent.addSubview(container)
        }
        return parent
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// Independent Core Text control with the same semantic color supplied three ways.
private struct Count: NSViewRepresentable {
    let mode: Mode
    func makeNSView(context: Context) -> Drawing {
        let view = Drawing()
        view.mode = mode
        return view
    }
    func updateNSView(_ nsView: Drawing, context: Context) {}

    final class Drawing: NSView {
        var mode = Mode.context
        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { preconditionFailure() }
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if mode == .attributed {
                attributes[.foregroundColor] = NSColor.labelColor
            } else {
                attributes[NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)] = true
                if mode == .fill {
                    NSColor.labelColor.setFill()
                } else {
                    let ink = mode == .opaquecontext ? NSColor.labelColor.withAlphaComponent(1) : .labelColor
                    context.setFillColor(ink.cgColor)
                }
            }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "1 of 2", attributes: attributes))
            let width = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            let label = NSTextField(labelWithString: "1 of 2")
            label.font = font
            label.sizeToFit()
            let y =
                floor((bounds.height - label.bounds.height) / 2) + label.bounds.height
                - label.firstBaselineOffsetFromTop
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: bounds.width - 111 - width, y: y)
            CTLineDraw(line, context)
        }
    }
}

private struct CountLabel: View {
    let opaque: Bool
    var body: some View {
        Text("1 of 2").font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(opaque ? Color(nsColor: .labelColor.withAlphaComponent(1)) : Color.primary).fixedSize()
            .padding(.trailing, 111).frame(width: 360, alignment: .trailing)
    }
}

private struct HostedCount: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        NSHostingView(rootView: CountLabel(opaque: false))
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct Panel: View {
    let mode: Mode
    let shadow: Bool

    @ViewBuilder
    var content: some View {
        switch mode {
        case .text, .opaquetext: CountLabel(opaque: mode == .opaquetext)
        case .attributed, .context, .fill, .opaquecontext: Count(mode: mode)
        case .hosted: HostedCount()
        case .swift, .reference:
            ZStack(alignment: .topLeading) {
                Color.clear
                if mode == .reference { CountLabel(opaque: false).frame(height: 40) }
                ForEach(Glyph.all.indices, id: \.self) { index in
                    let glyph = Glyph.all[index]
                    Image(avenSymbol: glyph.name)
                        .foregroundStyle(Color.primary.opacity(glyph.opacity))
                        .offset(x: glyph.x, y: 12)
                }
            }
        case .separate, .distinct:
            ZStack {
                if mode == .distinct { Count(mode: .context) }
                ForEach(Glyph.all.indices, id: \.self) { index in
                    Images(mode: mode, indices: [index])
                }
            }
        case .previous: Images(mode: mode, indices: [1])
        case .next: Images(mode: mode, indices: [2])
        case .close: Images(mode: mode, indices: [3])
        case .none: Images(mode: mode, indices: [])
        default: Images(mode: mode, indices: Array(Glyph.all.indices))
        }
    }

    var body: some View {
        let panel = content.frame(width: 360, height: 40)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        if shadow {
            panel.shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        } else {
            panel
        }
    }
}

@main @MainActor
private enum LayerCheck {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == "--guest-layer-check" else { exit(2) }
        let output = URL(fileURLWithPath: args[2], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let app = NSApplication.shared
        guard app.activationPolicy() == .prohibited, !app.isActive else {
            print("Unsupported activation policy", app.activationPolicy().rawValue, app.isActive)
            exit(3)
        }
        precondition(Glyph.all.allSatisfy { AvenIconCatalog.commands(for: $0.name)?.isEmpty == false })
        for dark in [false, true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for mode in Mode.allCases {
                for shadow in [false, true] {
                    let name = "\(dark ? "dark" : "light")-\(mode.rawValue)-\(shadow ? "shadow" : "flat").raw"
                    let data = try autoreleasepool { try render(mode, shadow, dark) }
                    try data.write(to: output.appendingPathComponent(name), options: .withoutOverwriting)
                }
            }
        }
        precondition(!app.isActive && app.keyWindow == nil)
        print("PASS offscreen Find layer controls")
    }

    static func render(_ mode: Mode, _ shadow: Bool, _ dark: Bool) throws -> Data {
        let content = (dark ? Color.white : Color.black).frame(width: 384, height: 100)
            .overlay(alignment: .topTrailing) {
                Panel(mode: mode, shadow: shadow).padding(.horizontal, 12).padding(.top, 12)
            }
            .environment(\.colorScheme, dark ? .dark : .light)
        let root = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 384, height: 100), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSApp.appearance
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let crop = CGRect(x: 12, y: root.isFlipped ? 12 : 48, width: 360, height: 40)
        guard !window.isVisible, !NSApp.isActive, window.backingScaleFactor == 1,
            let bitmap = root.bitmapImageRepForCachingDisplay(in: crop), bitmap.pixelsWide == 360,
            bitmap.pixelsHigh == 40
        else { throw CocoaError(.coderInvalidValue) }
        root.cacheDisplay(in: crop, to: bitmap)
        var data = Data(capacity: 360 * 40 * 4)
        for y in 0..<40 {
            for x in 0..<360 {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    throw CocoaError(.coderInvalidValue)
                }
                for component in [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent] {
                    data.append(UInt8((min(1, max(0, component)) * 255).rounded()))
                }
            }
        }
        precondition(!window.isVisible && !NSApp.isActive)
        return data
    }
}
