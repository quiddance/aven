import AppKit
import AvenKit
import CoreImage
import QuartzCore
import SwiftUI

struct BrowserBackground: View {
    let opacity: Double
    let themeColor: String?
    var grain = 0.0
    var gradient: SpaceGradient?
    var previewingTheme = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let backdropOpacity = reduceTransparency ? 1 : opacity
        let tintOpacity = 0.30 + 0.70 * backdropOpacity
        let strength = 0.52 * tintOpacity
        WindowBackground(
            color: colorScheme == .dark
                ? NSColor(srgbRed: 0.025, green: 0.045, blue: 0.065, alpha: 1) : .textBackgroundColor,
            opacity: backdropOpacity,
            tint: NSColor(Color(spaceHex: themeColor)).withAlphaComponent(
                themeColor == nil || gradient != nil ? 0 : 0.12 * tintOpacity / Workspace.defaultBackgroundOpacity),
            grain: reduceTransparency ? 0 : grain,
            gradientColors: gradient.map { gradient in
                gradient.hues.map { hue in
                    let color = Color.spaceHue(hue, saturation: gradient.saturation, scheme: colorScheme)
                    return NSColor(color).withAlphaComponent(strength).cgColor
                }
            } ?? [],
            animateTheme: !reduceMotion && !previewingTheme
        ).allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension Color {
    static func spaceAccent(gradient: SpaceGradient?, tint: String?, scheme: ColorScheme) -> Color {
        let brightness = scheme == .dark ? 0.88 : 0.57
        if let gradient {
            return Color(hue: gradient.hue, saturation: gradient.saturation, brightness: brightness)
        }
        if let tint, let color = NSColor(Color(spaceHex: tint)).usingColorSpace(.sRGB) {
            return Color(hue: color.hueComponent, saturation: color.saturationComponent, brightness: brightness)
        }
        return Color(spaceHex: scheme == .dark ? "#8CA7C1" : "#526E89")
    }

    static func spaceHue(_ hue: Double, saturation: Double, scheme: ColorScheme) -> Color {
        Color(
            hue: hue, saturation: scheme == .dark ? saturation : saturation * (0.59 / 0.70),
            brightness: scheme == .dark ? 0.78 : 0.99)
    }
}

private struct WindowBackground: NSViewRepresentable {
    let color: NSColor
    let opacity: Double
    let tint: NSColor
    let grain: Double
    let gradientColors: [CGColor]
    let animateTheme: Bool

    func makeNSView(context: Context) -> BrowserBackgroundView { BrowserBackgroundView() }
    func updateNSView(_ view: BrowserBackgroundView, context: Context) {
        view.update(
            color: color, opacity: opacity, tint: tint, grain: grain, gradientColors: gradientColors,
            animateTheme: animateTheme)
    }
}

final class BrowserBackgroundView: NSView {
    private let blur = NSVisualEffectView()
    private let surface = NSView()
    private let tintLayer = CALayer()
    private let gradient = CAGradientLayer()
    private let bottomTint = CAGradientLayer()
    private let grainView = BackgroundGrainView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        blur.identifier = NSUserInterfaceItemIdentifier("AvenWindowBackground")
        blur.material = .sidebar
        blur.blendingMode = .behindWindow
        blur.state = .active
        surface.wantsLayer = true
        grainView.wantsLayer = true
        surface.layer?.addSublayer(tintLayer)
        gradient.startPoint = CGPoint(x: 0, y: 0.60)
        gradient.endPoint = CGPoint(x: 1, y: 0.40)
        bottomTint.startPoint = CGPoint(x: 0.5, y: 0)
        bottomTint.endPoint = CGPoint(x: 0.5, y: 0.72)
        surface.layer?.addSublayer(gradient)
        surface.layer?.addSublayer(bottomTint)
        // Keep the texture inside the native backdrop, below SwiftUI and Chromium content.
        surface.addSubview(grainView)
        addSubview(surface)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        for view in subviews { view.frame = bounds }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = surface.bounds
        gradient.frame = surface.bounds
        bottomTint.frame = surface.bounds
        CATransaction.commit()
        grainView.frame = surface.bounds
    }

    func update(
        color: NSColor, opacity: Double, tint: NSColor, grain: Double, gradientColors: [CGColor], animateTheme: Bool
    ) {
        let animate = animateTheme && surface.layer?.backgroundColor != nil
        if opacity < 1 {
            if blur.superview == nil { addSubview(blur, positioned: .below, relativeTo: surface) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !animate {
            for layer in [surface.layer, tintLayer, gradient, bottomTint, grainView.layer] {
                layer?.removeAllAnimations()
            }
        }
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.surface.layer?.backgroundColor?.alpha == 1,
                (self.surface.layer?.presentation()?.backgroundColor?.alpha ?? 1) == 1
            else { return }
            self.blur.removeFromSuperview()
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let layer = surface.layer {
                update(layer, color: color.withAlphaComponent(opacity).cgColor, animate: animate)
            }
        }
        update(tintLayer, color: tint.cgColor, animate: animate)
        let clear = NSColor.clear.cgColor
        let pair = gradientColors.count >= 2 ? Array(gradientColors.prefix(2)) : [clear, clear]
        update(gradient, colors: pair, animate: animate)
        let bottom = gradientColors.count == 3 ? gradientColors[2] : clear
        update(bottomTint, colors: [bottom, bottom.copy(alpha: 0) ?? clear], animate: animate)
        if let layer = grainView.layer, layer.opacity != Float(grain * 0.18) {
            let previous = layer.presentation()?.opacity ?? layer.opacity
            layer.opacity = Float(grain * 0.18)
            transition(layer, keyPath: "opacity", from: previous, to: layer.opacity, animate: animate)
        }
        CATransaction.commit()
        if !animate && opacity == 1 { blur.removeFromSuperview() }
        needsLayout = true
    }

    private func update(_ layer: CALayer, color: CGColor, animate: Bool) {
        guard layer.backgroundColor != color else { return }
        let previous = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        layer.backgroundColor = color
        transition(layer, keyPath: "backgroundColor", from: previous, to: color, animate: animate)
    }

    private func update(_ layer: CAGradientLayer, colors: [CGColor], animate: Bool) {
        guard (layer.colors as? [CGColor]) != colors else { return }
        let previous = (layer.presentation()?.colors ?? layer.colors) as? [CGColor]
        layer.colors = colors
        transition(layer, keyPath: "colors", from: previous, to: colors, animate: animate)
    }

    private func transition(_ layer: CALayer, keyPath: String, from: Any?, to: Any, animate: Bool) {
        guard animate, let from else { return }
        let transition = CABasicAnimation(keyPath: keyPath)
        transition.fromValue = from
        transition.toValue = to
        transition.duration = 0.24
        transition.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        layer.add(transition, forKey: "spaceTheme")
    }
}

private final class BackgroundGrainView: NSView {
    private static let noise: NSImage? = {
        guard let output = CIFilter(name: "CIRandomGenerator")?.outputImage else { return nil }
        let monochrome = output.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        guard let image = CIContext().createCGImage(monochrome, from: CGRect(x: 0, y: 0, width: 128, height: 128))
        else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 128, height: 128))
    }()

    override func draw(_ dirtyRect: NSRect) {
        guard let noise = Self.noise else { return }
        NSColor(patternImage: noise).setFill()
        dirtyRect.fill()
    }
}
