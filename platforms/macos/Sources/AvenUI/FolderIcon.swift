import AvenCore
import SwiftUI

struct FolderIcon: View {
    let icon: String
    let expanded: Bool
    private var symbol: String? {
        if icon == "folder" { return nil }
        if SpaceSymbols.presets.contains(where: { $0.symbol == icon }) { return icon }
        return switch icon {
        case "📁", "📂": nil
        case "💻", "👨‍💻": "chevron.left.forwardslash.chevron.right"
        case "🔖": "bookmark.fill"
        case "🛠️", "🔧": "wrench.and.screwdriver.fill"
        case "⚡", "⚡️": "bolt.fill"
        case "🎬": "film"
        case "🎵": "music.note"
        case "⭐", "🌟": "star.fill"
        default: nil
        }
    }
    var body: some View {
        FolderIconFace(expanded: expanded) {
            if let symbol {
                Image(avenSymbol: symbol, size: 12, weight: .bold)
            } else if !["folder", "📁", "📂"].contains(icon) {
                Text(icon).font(.system(size: 12))
            }
        }
    }
}

struct FolderIconFace<Mark: View>: View {
    let expanded: Bool
    @ViewBuilder var mark: Mark
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            FolderBack(open: expanded ? 1 : 0).fill(.primary.opacity(0.08))
            FolderBack(open: expanded ? 1 : 0)
                .stroke(.primary.opacity(expanded ? 0.75 : 1), lineWidth: 1.5)
            FolderFront(open: expanded ? 1 : 0).fill(.background)
            FolderFront(open: expanded ? 1 : 0)
                .stroke(.primary, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            mark
                .offset(y: 2.5).frame(width: 22, height: 24)
                .modifier(FolderMarkOpening(progress: expanded ? 1 : 0))
        }.frame(width: 22, height: 24)
            .scaleEffect(expanded ? 0.94 : 1, anchor: UnitPoint(x: 0.06, y: 0.92))
            .offset(y: expanded ? -1.5 : -1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: expanded)
            .accessibilityHidden(true)
    }
}

struct FolderMarkOpening: GeometryEffect {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let width = 1 - 0.07 / 0.88 * progress, height = 1 - 0.13 / 0.62 * progress
        let shear = -size.width * 0.19 / (size.height * 0.62) * progress
        return ProjectionTransform(
            CGAffineTransform(
                a: width, b: 0, c: shear, d: height,
                tx: size.width * 0.06 * (1 - width) - size.height * 0.92 * shear,
                ty: size.height * 0.92 * (1 - height)))
    }
}

struct FolderBack: Shape {
    var open: CGFloat
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let left = rect.width * 0.06, right = rect.width * 0.94
        let lowerLeft = left, lowerRight = right
        let top = rect.height * 0.17, shoulder = rect.height * 0.28, bottom = rect.height * 0.92
        let radius: CGFloat = 1.5
        let width = 1 - 0.07 / 0.88 * open, shear = 0.20 * open
        let transform = CGAffineTransform(
            a: width, b: 0, c: shear, d: 1, tx: left * (1 - width) - bottom * shear, ty: 0)
        return Path { p in
            p.move(to: CGPoint(x: left, y: top + radius))
            p.addQuadCurve(to: CGPoint(x: left + radius, y: top), control: CGPoint(x: left, y: top))
            p.addLine(to: CGPoint(x: rect.width * 0.35, y: top))
            p.addLine(to: CGPoint(x: rect.width * 0.49, y: shoulder))
            p.addLine(to: CGPoint(x: right - radius, y: shoulder))
            p.addQuadCurve(to: CGPoint(x: right, y: shoulder + radius), control: CGPoint(x: right, y: shoulder))
            p.addLine(to: CGPoint(x: lowerRight, y: bottom - radius))
            p.addQuadCurve(to: CGPoint(x: lowerRight - radius, y: bottom), control: CGPoint(x: lowerRight, y: bottom))
            p.addLine(to: CGPoint(x: lowerLeft + radius, y: bottom))
            p.addQuadCurve(to: CGPoint(x: lowerLeft, y: bottom - radius), control: CGPoint(x: lowerLeft, y: bottom))
            p.closeSubpath()
        }.applying(transform)
    }
}

struct FolderFront: Shape {
    var open: CGFloat
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let top = rect.height * (0.30 + 0.13 * open), bottom = rect.height * 0.92
        let left = rect.width * (0.06 + 0.19 * open), right = rect.width * (0.94 + 0.13 * open)
        let lowerLeft = rect.width * 0.06, lowerRight = rect.width * (0.94 - 0.07 * open)
        let radius = 2.5 - open
        return Path { p in
            p.move(to: CGPoint(x: left + radius, y: top))
            p.addLine(to: CGPoint(x: right - radius, y: top))
            p.addQuadCurve(to: CGPoint(x: right, y: top + radius), control: CGPoint(x: right, y: top))
            p.addLine(to: CGPoint(x: lowerRight, y: bottom - radius))
            p.addQuadCurve(to: CGPoint(x: lowerRight - radius, y: bottom), control: CGPoint(x: lowerRight, y: bottom))
            p.addLine(to: CGPoint(x: lowerLeft + radius, y: bottom))
            p.addQuadCurve(to: CGPoint(x: lowerLeft, y: bottom - radius), control: CGPoint(x: lowerLeft, y: bottom))
            p.addLine(to: CGPoint(x: left, y: top + radius))
            p.addQuadCurve(to: CGPoint(x: left + radius, y: top), control: CGPoint(x: left, y: top))
        }
    }
}
