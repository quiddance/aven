import SwiftUI

extension SkyIllustration {
    func drawFolio(in context: GraphicsContext) {
        var trail = Path()
        trail.move(to: CGPoint(x: 24, y: 142))
        trail.addCurve(
            to: CGPoint(x: 51, y: 106), control1: CGPoint(x: 67, y: 136), control2: CGPoint(x: 74, y: 101))
        trail.addCurve(
            to: CGPoint(x: 91, y: 145), control1: CGPoint(x: 32, y: 111), control2: CGPoint(x: 58, y: 154))
        trail.addQuadCurve(to: CGPoint(x: 121, y: 126), control: CGPoint(x: 106, y: 141))
        context.stroke(
            trail, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 5]))

        var paper = context
        paper.translateBy(x: 161, y: 102)
        paper.rotate(by: .degrees(-11))
        let sheet = polygon([(-44, -45), (44, -45), (44, 24), (23, 45), (-44, 45)])
        paper.drawLayer { layer in
            layer.addFilter(.shadow(color: .indigo.opacity(0.36), radius: 5, y: 6))
            layer.fill(sheet, with: .color(.white))
        }
        paper.fill(
            sheet,
            with: .linearGradient(
                Gradient(colors: [.white, Color(red: 0.86, green: 0.91, blue: 1)]),
                startPoint: CGPoint(x: -25, y: -30), endPoint: CGPoint(x: 30, y: 43)))
        for y in stride(from: -35, through: 35, by: 10) {
            for x in stride(from: -35, through: 35, by: 10) where x < 23 || y < 24 {
                let dot = CGRect(x: CGFloat(x) - 0.9, y: CGFloat(y) - 0.9, width: 1.8, height: 1.8)
                paper.fill(Path(ellipseIn: dot), with: .color(.indigo.opacity(0.22)))
            }
        }
        paper.fill(
            polygon([(23, 45), (23, 24), (44, 24)]),
            with: .linearGradient(
                Gradient(colors: [Color(red: 0.68, green: 0.8, blue: 1), Color(red: 0.32, green: 0.45, blue: 0.87)]),
                startPoint: CGPoint(x: 24, y: 24), endPoint: CGPoint(x: 34, y: 35)))

        var line = Path()
        line.move(to: CGPoint(x: -44, y: 16))
        line.addCurve(
            to: CGPoint(x: -14, y: -17), control1: CGPoint(x: -24, y: 7), control2: CGPoint(x: -3, y: -17))
        line.addCurve(
            to: CGPoint(x: -21, y: 15), control1: CGPoint(x: -24, y: -17), control2: CGPoint(x: -36, y: 21))
        line.addCurve(
            to: CGPoint(x: 11, y: 7), control1: CGPoint(x: -5, y: 9), control2: CGPoint(x: -3, y: -13))
        paper.stroke(
            line, with: .color(Color(red: 0.26, green: 0.39, blue: 0.88)),
            style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))

        let tip = CGPoint(x: 11, y: 7)
        paper.translateBy(x: tip.x, y: tip.y)
        paper.rotate(by: .degrees(-31))
        paper.drawLayer { pencil in
            pencil.addFilter(.shadow(color: .indigo.opacity(0.32), radius: 3, y: 4))
            drawPencil(in: pencil)
        }
    }

    private func drawPencil(in pencil: GraphicsContext) {
        let barrel = Path(roundedRect: CGRect(x: 22, y: -10, width: 95, height: 20), cornerRadius: 5)
        pencil.fill(barrel, with: .color(Color(red: 1, green: 0.46, blue: 0.44)))
        pencil.fill(
            polygon([(0, 0), (23, -10), (35, 0), (23, 10)]),
            with: .color(Color(red: 1, green: 0.89, blue: 0.67)))
        pencil.fill(polygon([(0, 0), (26, 2), (23, 10)]), with: .color(Color(red: 0.94, green: 0.65, blue: 0.47)))
        pencil.fill(polygon([(0, 0), (8, -3.5), (8, 3.5)]), with: .color(Color(red: 0.15, green: 0.22, blue: 0.5)))
        pencil.fill(
            polygon([(23, -10), (94, -10), (94, -4), (26, -4)]),
            with: .color(Color(red: 1, green: 0.9, blue: 0.51)))
        pencil.fill(
            polygon([(26, -4), (94, -4), (94, 4), (26, 4), (22, 0)]),
            with: .color(Color(red: 1, green: 0.72, blue: 0.18)))
        pencil.fill(
            polygon([(26, 4), (94, 4), (94, 10), (23, 10)]),
            with: .color(Color(red: 0.96, green: 0.45, blue: 0.13)))
        pencil.fill(
            Path(CGRect(x: 93, y: -10, width: 10, height: 20)),
            with: .linearGradient(
                Gradient(colors: [
                    .white, Color(red: 0.74, green: 0.83, blue: 1), Color(red: 0.43, green: 0.5, blue: 0.8),
                ]),
                startPoint: CGPoint(x: 95, y: -10), endPoint: CGPoint(x: 95, y: 10)))
    }
}
