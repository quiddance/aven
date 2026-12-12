import AvenCore
import SwiftUI
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

extension Color {
    package init(spaceHex: String?) {
        let value = UInt32(spaceHex?.dropFirst() ?? "", radix: 16) ?? 0x777777
        self.init(
            red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255)
    }
    package var spaceHex: String {
        let (red, green, blue) = spaceRGB
        return String(
            format: "#%02X%02X%02X", Int((red * 255).rounded()),
            Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    private var spaceRGB: (CGFloat, CGFloat, CGFloat) {
        #if os(macOS)
            let color = NSColor(self).usingColorSpace(.sRGB) ?? .gray
            return (color.redComponent, color.greenComponent, color.blueComponent)
        #else
            var red: CGFloat = 0.5
            var green: CGFloat = 0.5
            var blue: CGFloat = 0.5
            UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil)
            return (red, green, blue)
        #endif
    }

    var spaceHSB: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        #if os(macOS)
            let color = NSColor(self).usingColorSpace(.sRGB) ?? .gray
            return (color.hueComponent, color.saturationComponent, color.brightnessComponent)
        #else
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            var brightness: CGFloat = 0.5
            UIColor(self).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            return (hue, saturation, brightness)
        #endif
    }
}

extension Color {
    package static func spaceAccent(gradient: SpaceGradient?, tint: String?, scheme: ColorScheme) -> Color {
        let brightness = scheme == .dark ? 0.88 : 0.57
        if let gradient {
            return Color(hue: gradient.hue, saturation: gradient.saturation, brightness: brightness)
        }
        if let tint {
            let color = Color(spaceHex: tint).spaceHSB
            return Color(hue: color.hue, saturation: color.saturation, brightness: brightness)
        }
        return Color(spaceHex: scheme == .dark ? "#8CA7C1" : "#526E89")
    }

    package static func spaceHue(_ hue: Double, saturation: Double, scheme: ColorScheme) -> Color {
        Color(
            hue: hue, saturation: scheme == .dark ? saturation : saturation * (0.59 / 0.70),
            brightness: scheme == .dark ? 0.78 : 0.99)
    }
}

extension SpaceTheme.Appearance {
    package var colorScheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
