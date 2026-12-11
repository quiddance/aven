import AppKit
import AvenKit
import SwiftUI

@MainActor enum AvenIcon {
    // Native menus need images; reuse also keeps artwork identity stable during transitions.
    private static let templates = NSCache<NSString, NSImage>()

    static func image(_ symbol: String, size: CGFloat, bold: Bool = false, color: NSColor = .labelColor) -> NSImage {
        let key = "\(symbol)/\(size)/\(bold)" as NSString
        let template = color == .labelColor
        if template, let image = templates.object(forKey: key) { return image }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            color.setFill()
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let commands =
                AvenIconCatalog.commands(for: symbol, bold: bold)
                ?? AvenIconCatalog.commands(for: "questionmark") ?? []
            context.addPath(AvenIconShape(commands: commands).path(in: rect).cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = template
        if template { templates.setObject(image, forKey: key) }
        return image
    }
}

extension Image {
    @MainActor init(avenSymbol symbol: String, size: CGFloat = 16, weight: Font.Weight = .regular) {
        self.init(nsImage: AvenIcon.image(symbol, size: size, bold: weight == .bold || weight == .semibold))
        self = self.renderingMode(.template)
    }
}

struct AvenIconShape: Shape {
    let commands: [[Double]]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for command in commands {
            guard let verb = command.first else { continue }
            switch (Int(verb), command.count) {
            case (0, 3): path.move(to: CGPoint(x: command[1], y: command[2]))
            case (1, 3): path.addLine(to: CGPoint(x: command[1], y: command[2]))
            case (2, 7):
                path.addCurve(
                    to: CGPoint(x: command[5], y: command[6]),
                    control1: CGPoint(x: command[1], y: command[2]), control2: CGPoint(x: command[3], y: command[4]))
            case (3, 5):
                path.addQuadCurve(
                    to: CGPoint(x: command[3], y: command[4]), control: CGPoint(x: command[1], y: command[2]))
            case (4, 1): path.closeSubpath()
            default: continue
            }
        }
        return path.applying(
            CGAffineTransform(scaleX: rect.width / 256, y: rect.height / 256)
                .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

@MainActor extension Label where Title == Text, Icon == Image {
    init(_ title: LocalizedStringKey, avenSymbol: String) {
        self.init {
            Text(title)
        } icon: {
            Image(avenSymbol: avenSymbol, size: 14)
        }
    }
    init<S: StringProtocol>(_ title: S, avenSymbol: String) {
        self.init {
            Text(title)
        } icon: {
            Image(avenSymbol: avenSymbol, size: 14)
        }
    }
}

struct AvenUnavailableView: View {
    let title: String
    let symbol: String
    let description: Text?

    init(_ title: String, avenSymbol: String, description: Text? = nil) {
        self.title = title
        self.symbol = avenSymbol
        self.description = description
    }
    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(avenSymbol: symbol, size: 48, weight: .bold)
            }
        } description: {
            description
        }
    }
}

@MainActor extension Button where Label == SwiftUI.Label<Text, Image> {
    init(_ title: LocalizedStringKey, avenSymbol: String, action: @escaping () -> Void) {
        self.init(action: action) { SwiftUI.Label(title, avenSymbol: avenSymbol) }
    }
}

@MainActor extension Menu where Label == SwiftUI.Label<Text, Image> {
    init(_ title: LocalizedStringKey, avenSymbol: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { SwiftUI.Label(title, avenSymbol: avenSymbol) }
    }
}
