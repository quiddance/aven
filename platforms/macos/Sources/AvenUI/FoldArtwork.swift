import SwiftUI

// Aven Press Kit, Vector masters (3:10, 3:58, 3:65, 3:72). Native coordinates
// from the 1024-unit SVG masters. Keep all faces in the same coordinate space.
enum FoldArtwork {
    static let silhouette = Path { path in
        path.move(to: .init(x: 185, y: 713))
        path.addCurve(to: .init(x: 193, y: 683), control1: .init(x: 185, y: 702), control2: .init(x: 188, y: 693))
        path.addLine(to: .init(x: 383, y: 313))
        path.addCurve(to: .init(x: 487, y: 250), control1: .init(x: 405, y: 270), control2: .init(x: 440, y: 250))
        path.addLine(to: .init(x: 539, y: 250))
        path.addCurve(to: .init(x: 631, y: 316), control1: .init(x: 587, y: 250), control2: .init(x: 614, y: 278))
        path.addLine(to: .init(x: 765, y: 583))
        path.addCurve(to: .init(x: 825, y: 586), control1: .init(x: 785, y: 583.5), control2: .init(x: 805, y: 584.5))
        path.addCurve(to: .init(x: 843, y: 620), control1: .init(x: 847, y: 587), control2: .init(x: 853, y: 599))
        path.addLine(to: .init(x: 792, y: 727))
        path.addCurve(to: .init(x: 737, y: 763), control1: .init(x: 780, y: 752), control2: .init(x: 764, y: 763))
        path.addLine(to: .init(x: 685, y: 763))
        path.addCurve(to: .init(x: 620, y: 721), control1: .init(x: 654, y: 763), control2: .init(x: 634, y: 748))
        path.addLine(to: .init(x: 590, y: 659))
        path.addLine(to: .init(x: 498, y: 473))
        path.addLine(to: .init(x: 375, y: 721))
        path.addCurve(to: .init(x: 311, y: 764), control1: .init(x: 361, y: 750), control2: .init(x: 340, y: 764))
        path.addLine(to: .init(x: 235, y: 764))
        path.addCurve(to: .init(x: 185, y: 713), control1: .init(x: 206, y: 764), control2: .init(x: 185, y: 741))
        path.closeSubpath()
    }

    static let back = Path { path in
        path.move(to: .init(x: 497.5, y: 472))
        path.addLine(to: .init(x: 552, y: 367))
        path.addCurve(to: .init(x: 630.4, y: 315), control1: .init(x: 579, y: 318), control2: .init(x: 610, y: 292))
        path.addLine(to: .init(x: 765.6, y: 584))
        path.addCurve(to: .init(x: 590.5, y: 660), control1: .init(x: 681, y: 582), control2: .init(x: 664, y: 592))
        path.closeSubpath()
    }

    static let rise = Path { path in
        path.move(to: .init(x: 185, y: 713))
        path.addCurve(to: .init(x: 193, y: 683), control1: .init(x: 185, y: 702), control2: .init(x: 188, y: 693))
        path.addLine(to: .init(x: 383, y: 313))
        path.addCurve(to: .init(x: 487, y: 250), control1: .init(x: 405, y: 270), control2: .init(x: 440, y: 250))
        path.addLine(to: .init(x: 539, y: 250))
        path.addCurve(to: .init(x: 631, y: 316), control1: .init(x: 587, y: 250), control2: .init(x: 614, y: 278))
        path.addCurve(to: .init(x: 553, y: 368), control1: .init(x: 610, y: 293), control2: .init(x: 580, y: 319))
        path.addLine(to: .init(x: 498, y: 473))
        path.addLine(to: .init(x: 375, y: 721))
        path.addCurve(to: .init(x: 311, y: 764), control1: .init(x: 361, y: 750), control2: .init(x: 340, y: 764))
        path.addLine(to: .init(x: 235, y: 764))
        path.addCurve(to: .init(x: 185, y: 713), control1: .init(x: 206, y: 764), control2: .init(x: 185, y: 741))
        path.closeSubpath()
    }

    static let turn = Path { path in
        path.move(to: .init(x: 590, y: 659))
        path.addCurve(to: .init(x: 765, y: 583), control1: .init(x: 663, y: 591), control2: .init(x: 681, y: 581))
        path.addCurve(to: .init(x: 825, y: 586), control1: .init(x: 785, y: 583.5), control2: .init(x: 805, y: 584.5))
        path.addCurve(to: .init(x: 843, y: 620), control1: .init(x: 847, y: 587), control2: .init(x: 853, y: 599))
        path.addLine(to: .init(x: 792, y: 727))
        path.addCurve(to: .init(x: 737, y: 763), control1: .init(x: 780, y: 752), control2: .init(x: 764, y: 763))
        path.addLine(to: .init(x: 685, y: 763))
        path.addCurve(to: .init(x: 620, y: 721), control1: .init(x: 654, y: 763), control2: .init(x: 634, y: 748))
        path.addLine(to: .init(x: 590, y: 659))
        path.closeSubpath()
    }

    static let edge = Path { path in
        path.move(to: .init(x: 383, y: 313))
        path.addCurve(to: .init(x: 487, y: 250), control1: .init(x: 405, y: 270), control2: .init(x: 440, y: 250))
        path.addLine(to: .init(x: 539, y: 250))
        path.addCurve(to: .init(x: 631, y: 316), control1: .init(x: 587, y: 250), control2: .init(x: 614, y: 278))
        path.addCurve(to: .init(x: 539, y: 252), control1: .init(x: 611, y: 278), control2: .init(x: 586, y: 252))
        path.addLine(to: .init(x: 487, y: 252))
        path.addCurve(to: .init(x: 383, y: 313), control1: .init(x: 440, y: 252), control2: .init(x: 405, y: 272))
        path.closeSubpath()
        path.move(to: .init(x: 590, y: 659))
        path.addCurve(to: .init(x: 765, y: 583), control1: .init(x: 663, y: 591), control2: .init(x: 681, y: 581))
        path.addCurve(to: .init(x: 590, y: 661), control1: .init(x: 685, y: 583), control2: .init(x: 663, y: 594))
        path.closeSubpath()
    }
}
