import SwiftUI

package struct FolderIcon: View {
    let icon: String
    let expanded: Bool
    package init(icon: String, expanded: Bool) {
        self.icon = icon
        self.expanded = expanded
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var symbol: String? {
        switch icon {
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
    package var body: some View {
        ZStack {
            Image(systemName: "folder").resizable().scaledToFit().opacity(expanded ? 0.55 : 1)
            FolderFront(open: expanded ? 1 : 0).fill(.background.opacity(0.8))
            FolderFront(open: expanded ? 1 : 0).stroke(.primary, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold)).offset(y: expanded ? 3 : 2)
            } else if !["📁", "📂"].contains(icon) {
                Text(icon).font(.system(size: 10)).offset(y: expanded ? 3 : 2)
            }
        }.frame(width: 22, height: 22)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: expanded)
            .accessibilityHidden(true)
    }
}

private struct FolderFront: Shape {
    var open: CGFloat
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let left = rect.width * (0.06 - open * 0.08), right = rect.width * (0.94 + open * 0.08)
        let top = rect.height * (0.34 + open * 0.10), bottom = rect.height * 0.90, radius: CGFloat = 2
        return Path { p in
            p.move(to: CGPoint(x: left + radius, y: top))
            p.addLine(to: CGPoint(x: right - radius, y: top))
            p.addQuadCurve(to: CGPoint(x: right, y: top + radius), control: CGPoint(x: right, y: top))
            p.addLine(to: CGPoint(x: rect.width * 0.94, y: bottom - radius))
            p.addQuadCurve(
                to: CGPoint(x: rect.width * 0.94 - radius, y: bottom), control: CGPoint(x: rect.width * 0.94, y: bottom)
            )
            p.addLine(to: CGPoint(x: rect.width * 0.06 + radius, y: bottom))
            p.addQuadCurve(
                to: CGPoint(x: rect.width * 0.06, y: bottom - radius), control: CGPoint(x: rect.width * 0.06, y: bottom)
            )
            p.addLine(to: CGPoint(x: left, y: top + radius))
            p.addQuadCurve(to: CGPoint(x: left + radius, y: top), control: CGPoint(x: left, y: top))
        }
    }
}
