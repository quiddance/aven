import SwiftUI

struct GlanceEmptyState: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            PaperPlaneIllustration()
        }
    }
}

struct PaperPlaneIllustration: View {
    var body: some View { SkyIllustration(subject: .plane) }
}

struct SkyIllustration: View {
    enum Subject { case plane, folio }
    let subject: Subject
    @Environment(\.colorScheme) private var scheme
    private static let canvas = CGSize(width: 304, height: 206)

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / Self.canvas.width, size.height / Self.canvas.height)
            context.translateBy(
                x: (size.width - scale * Self.canvas.width) / 2,
                y: (size.height - scale * Self.canvas.height) / 2)
            context.scaleBy(x: scale, y: scale)
            drawSky(in: context)
            drawStars(in: context)
            switch subject {
            case .plane: drawFlight(in: &context)
            case .folio: drawFolio(in: context)
            }
        }
        .aspectRatio(Self.canvas, contentMode: .fit)
        .frame(maxWidth: Self.canvas.width)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawSky(in context: GraphicsContext) {
        var sky = context
        let dark = scheme == .dark
        let horizon = dark ? Color(red: 0.96, green: 0.58, blue: 0.47) : Color(red: 1, green: 0.81, blue: 0.6)
        let zenith = dark ? Color(red: 0.12, green: 0.15, blue: 0.38) : Color(red: 0.39, green: 0.66, blue: 0.97)
        let twilight = dark ? Color(red: 0.44, green: 0.4, blue: 0.73) : Color(red: 0.76, green: 0.83, blue: 1)
        let disc = Path(ellipseIn: CGRect(x: 65, y: 16, width: 174, height: 174))
        sky.clip(to: disc)
        sky.fill(
            disc,
            with: .linearGradient(
                Gradient(colors: [zenith, twilight, horizon]), startPoint: CGPoint(x: 152, y: 16),
                endPoint: CGPoint(x: 152, y: 141)))
        let sun = CGPoint(x: 113, y: 109)
        sky.fill(
            disc,
            with: .radialGradient(
                Gradient(colors: [.orange.opacity(0.55), .clear]), center: sun, startRadius: 14, endRadius: 52))
        sky.fill(
            Path(ellipseIn: CGRect(x: sun.x - 17, y: sun.y - 17, width: 34, height: 34)),
            with: .color(Color(red: 1, green: 0.95, blue: 0.78)))
        let ridge = Color(red: 0.15, green: 0.2, blue: 0.43)
        sky.fill(
            polygon([
                (55, 132), (88, 113), (122, 134), (159, 106), (197, 130), (224, 104), (250, 120), (250, 200), (55, 200),
            ]),
            with: .color(ridge.opacity(0.32)))
        sky.fill(
            polygon([(54, 164), (112, 132), (140, 144), (194, 111), (255, 148), (255, 200), (54, 200)]),
            with: .color(ridge.opacity(0.56)))
        sky.fill(
            polygon([(48, 132), (99, 150), (127, 145), (174, 161), (248, 125), (248, 200), (48, 200)]),
            with: .color(ridge.opacity(dark ? 0.96 : 0.78)))
        for (x, y, width) in [(75.0, 87.0, 29.0), (90, 91, 18), (196, 103, 37), (189, 107, 21)] {
            let streak = CGRect(x: x, y: y, width: width, height: 1.5)
            sky.fill(Path(roundedRect: streak, cornerRadius: 1), with: .color(.white.opacity(0.5)))
        }
    }

    var ink: Color { scheme == .dark ? .white : Color(red: 0.17, green: 0.28, blue: 0.56) }

    private func drawStars(in context: GraphicsContext) {
        let stars: [(Double, Double, Double, Color)] = [
            (60, 57, 7, ink.opacity(0.68)), (267, 83, 8, .orange), (250, 94, 3, ink.opacity(0.68)),
            (122, 44, 4, .white), (172, 31, 2.5, .white),
        ]
        for (x, y, r, color) in stars {
            let sparkle = polygon([
                (x, y - r), (x + r * 0.23, y - r * 0.23), (x + r * 0.78, y), (x + r * 0.23, y + r * 0.23),
                (x, y + r), (x - r * 0.23, y + r * 0.23), (x - r * 0.78, y), (x - r * 0.23, y - r * 0.23),
            ])
            context.fill(sparkle, with: .color(color))
        }
    }

    private func drawFlight(in context: inout GraphicsContext) {
        var trail = Path()
        trail.move(to: CGPoint(x: 20, y: 141))
        trail.addCurve(
            to: CGPoint(x: 53, y: 105), control1: CGPoint(x: 57, y: 139), control2: CGPoint(x: 78, y: 105))
        trail.addCurve(
            to: CGPoint(x: 91, y: 144), control1: CGPoint(x: 29, y: 105), control2: CGPoint(x: 54, y: 156))
        trail.addQuadCurve(to: CGPoint(x: 158, y: 92), control: CGPoint(x: 122, y: 133))
        context.stroke(
            trail, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 5]))
        let tip = (250.0, 32.0)
        let wing = (119.0, 69.0)
        let fold = (158.0, 81.0)
        let tail = (164.0, 111.0)
        let keel = (174.0, 88.0)
        let lowerWing = (211.0, 118.0)
        context.drawLayer { plane in
            plane.addFilter(.shadow(color: .indigo.opacity(0.3), radius: 6, y: 6))
            plane.fill(polygon([tip, wing, fold, tail, keel, lowerWing]), with: .color(.white))
        }
        context.fill(polygon([tip, fold, tail]), with: .color(Color(red: 0.34, green: 0.48, blue: 0.87)))
        context.fill(polygon([tip, tail, keel]), with: .color(Color(red: 0.17, green: 0.26, blue: 0.61)))
        context.fill(
            polygon([tip, keel, lowerWing]),
            with: .linearGradient(
                Gradient(colors: [.white, Color(red: 0.71, green: 0.83, blue: 1)]),
                startPoint: CGPoint(x: 218, y: 55), endPoint: CGPoint(x: 196, y: 113)))
    }

    func polygon(_ points: [(Double, Double)]) -> Path {
        Path { path in
            for (x, y) in points {
                let point = CGPoint(x: x, y: y)
                if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}
