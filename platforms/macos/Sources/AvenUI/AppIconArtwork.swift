import AppKit
import AvenCore
import SwiftUI

extension Color {
    init(iconRGB value: UInt32) {
        self.init(
            .sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
            blue: Double(value & 255) / 255)
    }
}

private struct FoldPalette {
    typealias Stops = [(UInt32, Double)]
    let rect: CGRect
    let radius: CGFloat
    let shadow: UInt32
    let ribbonOpacity: Double
    let back: Stops
    let rise: Stops
    let turn: Stops
    let tile: Stops

    static func palette(_ preset: AppIconPreset) -> Self {
        switch preset {
        case .ivory:
            return Self(
                rect: CGRect(x: 108, y: 108, width: 796, height: 813), radius: 209, shadow: 0x835531,
                ribbonOpacity: 0.16,
                back: [(0x000F54, 0), (0x001A8C, 0.11), (0x0028B9, 0.44), (0x0039DD, 1)],
                rise: [(0x1766FF, 0), (0x0047F8, 0.17), (0x003EEC, 0.69), (0x0039DE, 0.92), (0x0232D1, 1)],
                turn: [(0xBCCBFF, 0), (0x97ADFB, 0.43), (0x6587FA, 1)],
                tile: [
                    (0xFFFDF6, 0), (0xFBF1E3, 0.02), (0xF9EDDE, 0.5), (0xF8E9D7, 0.89), (0xF6E5D0, 0.98), (0xEEDCC7, 1),
                ])
        case .cobalt:
            return Self(
                rect: CGRect(x: 95, y: 107, width: 822, height: 823), radius: 212, shadow: 0x001475,
                ribbonOpacity: 0.40,
                back: [(0x4D6B9A, 0), (0x87A5D8, 0.12), (0xA1BDED, 0.44), (0xAFC9F7, 1)],
                rise: [(0xFFFCF6, 0), (0xF8F4EF, 0.08), (0xF7F3EE, 0.76), (0xF5F0EB, 1)],
                turn: [(0xEBF3FF, 0), (0xDDE9FC, 0.5), (0xCFDFFB, 1)],
                tile: [
                    (0x427BFF, 0), (0x1552ED, 0.02), (0x0D47E1, 0.19), (0x0338D1, 0.51), (0x0023AE, 0.96),
                    (0x001E9C, 1),
                ])
        case .midnight:
            return Self(
                rect: CGRect(x: 97, y: 107, width: 815, height: 823), radius: 211, shadow: 0x060B1A,
                ribbonOpacity: 0.40,
                back: [(0x12296A, 0), (0x2846A4, 0.13), (0x395BC3, 0.48), (0x4163CF, 1)],
                rise: [(0x8AA6FF, 0), (0x7998FB, 0.2), (0x7796FA, 0.72), (0x688BFB, 1)],
                turn: [(0xC7D3FF, 0), (0xB7C4FD, 0.5), (0xA7B8FC, 1)],
                tile: [(0x384259, 0), (0x1D253A, 0.37), (0x13192D, 0.75), (0x111728, 1)])
        case .ember:
            return Self(
                rect: CGRect(x: 106, y: 109, width: 800, height: 811), radius: 210, shadow: 0x751A06,
                ribbonOpacity: 0.35,
                back: [(0x99522E, 0), (0xCE8960, 0.12), (0xE8AC86, 0.45), (0xF0B78E, 1)],
                rise: [(0xFFF7E6, 0), (0xFCEFD9, 0.06), (0xFBECD7, 0.58), (0xFCEAD4, 1)],
                turn: [(0xFFECC6, 0), (0xFCE2B0, 0.5), (0xFCD99F, 1)],
                tile: [
                    (0xFF9874, 0), (0xF67A55, 0.02), (0xE76846, 0.14), (0xD6563B, 0.48), (0xC0442F, 0.96),
                    (0xB53E27, 1),
                ])
        }
    }
}

/// The same artwork drives the live canvas, swatches and flattened PNG.
struct AppIconArtwork: View {
    let design: AppIconDesign
    var showRibbon = true

    static func swatch(_ preset: AppIconPreset) -> AnyShapeStyle {
        let palette = FoldPalette.palette(preset)
        let colors = [palette.rise[1], palette.back[2], palette.turn[1]].map { Color(iconRGB: $0.0) }
        return AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    var body: some View {
        Canvas { context, size in
            // The transform also scales filter radii and offsets in the smaller previews.
            let scale = min(size.width, size.height) / 1024
            context.scaleBy(x: scale, y: scale)
            let preset: AppIconPreset? = if case .preset(let name) = design.background { name } else { nil }
            let base = FoldPalette.palette(preset ?? .ivory)
            let tile = Path(roundedRect: base.rect, cornerRadius: base.radius)
            let shadow = preset == nil ? Color.black : Color(iconRGB: base.shadow)
            var surface = context
            surface.addFilter(.shadow(color: shadow.opacity(0.20), radius: 12, y: 11))
            if let preset {
                surface.fill(
                    tile, with: paint(base.tile, preset == .midnight ? (235, 115, 700, 785) : (496, 108, 540, 921)))
            } else {
                let colors = design.background.colors.map(Color.init(iconRGB:))
                if colors.count == 1 {
                    surface.fill(tile, with: .color(colors[0]))
                } else {
                    let end = CGPoint(x: base.rect.maxX, y: base.rect.maxY)
                    surface.fill(
                        tile,
                        with: .linearGradient(
                            Gradient(colors: Array(colors.prefix(2))), startPoint: base.rect.origin, endPoint: end))
                    if colors.count == 3 {
                        context.fill(
                            tile,
                            with: .linearGradient(
                                Gradient(colors: [colors[2].opacity(0), colors[2]]),
                                startPoint: CGPoint(x: end.x, y: base.rect.minY), endPoint: end))
                    }
                }
            }
            guard showRibbon else { return }
            // The master casts one shadow from the continuous silhouette, independent of face opacity.
            var cast = context
            cast.translateBy(x: 0, y: 13)
            cast.addFilter(.blur(radius: 12))
            cast.fill(FoldArtwork.silhouette, with: .color(shadow.opacity(preset == nil ? 0.32 : base.ribbonOpacity)))
            let ink = Color(iconRGB: design.ink)
            switch design.style {
            case .solid:
                context.fill(FoldArtwork.silhouette, with: .color(ink))
            case .translucent:
                context.fill(FoldArtwork.back, with: .color(ink.opacity(0.5)))
                context.fill(FoldArtwork.rise, with: .color(ink))
                context.fill(FoldArtwork.turn, with: .color(ink))
            case .fold:
                let palette = FoldPalette.palette(design.ribbon)
                let tinted = design.tint != nil
                context.fill(
                    FoldArtwork.back,
                    with: tinted
                        ? shaded(ink, .black, [0.58, 0.30, 0.12], (521, 418, 686, 501))
                        : paint(palette.back, (521, 418, 686, 501)))
                context.fill(
                    FoldArtwork.rise,
                    with: tinted
                        ? shaded(ink, .white, [0.16, 0, 0], (454, 250, 461, 764))
                        : paint(palette.rise, (454, 250, 461, 764)))
                context.fill(
                    FoldArtwork.turn,
                    with: tinted
                        ? shaded(ink, .white, [0.52, 0.26, 0.10], (704, 580, 675, 764))
                        : paint(palette.turn, (704, 580, 675, 764)))
                context.fill(FoldArtwork.edge, with: .color(.white.opacity(0.45)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private typealias Axis = (CGFloat, CGFloat, CGFloat, CGFloat)

    private func paint(_ stops: FoldPalette.Stops, _ axis: Axis) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(stops: stops.map { .init(color: Color(iconRGB: $0.0), location: $0.1) }),
            startPoint: .init(x: axis.0, y: axis.1), endPoint: .init(x: axis.2, y: axis.3))
    }

    private func shaded(_ ink: Color, _ shade: Color, _ amounts: [Double], _ axis: Axis) -> GraphicsContext.Shading {
        let colors = amounts.map { fraction in
            Color(nsColor: NSColor(ink).blended(withFraction: fraction, of: NSColor(shade)) ?? NSColor(ink))
        }
        return .linearGradient(
            Gradient(colors: colors), startPoint: .init(x: axis.0, y: axis.1), endPoint: .init(x: axis.2, y: axis.3))
    }

    @MainActor func render() -> CGImage? {
        guard design.isValid else { return nil }
        return ImageRenderer(content: self.frame(width: 1024, height: 1024)).cgImage
    }

    @MainActor func png() throws -> Data {
        guard let image = render(),
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
