import Foundation

/// The original preset remains a usable fallback on clients without custom icons.
package enum AppIconPreset: String, CaseIterable, Codable, Sendable {
    case ivory, cobalt, midnight, ember

    package var ink: UInt32 {
        switch self {
        case .ivory: 0x0047F8
        case .cobalt, .ember: 0xFFFFFF
        case .midnight: 0x7998FB
        }
    }

    package var tile: UInt32 {
        switch self {
        case .ivory: 0xF9EDDE
        case .cobalt: 0x0338D1
        case .midnight: 0x1D253A
        case .ember: 0xD6563B
        }
    }
}

package struct AppIconDesign: Codable, Equatable, Sendable {
    package enum Style: String, CaseIterable, Codable, Sendable {
        case fold, translucent, solid
    }

    package enum Background: Codable, Equatable, Sendable {
        case preset(AppIconPreset)
        case solid(UInt32)
        case gradient(SpaceGradient, brightness: Double)

        package var isValid: Bool {
            switch self {
            case .preset: true
            case .solid(let color): color <= 0xFFFFFF
            case .gradient(let wheel, let brightness): wheel.isValid && (0...1).contains(brightness)
            }
        }

        /// sRGB stops. Use the same values for rendering and automatic contrast.
        package var colors: [UInt32] {
            switch self {
            case .preset(let preset): return [preset.tile]
            case .solid(let color): return [color]
            case .gradient(let wheel, let brightness):
                return wheel.hues.map { hue in
                    func channel(_ offset: Double) -> UInt32 {
                        let phase = (hue * 6 + offset).truncatingRemainder(dividingBy: 6)
                        let amount = max(0, min(phase, 4 - phase, 1))
                        return UInt32((255 * brightness * (1 - wheel.saturation * amount)).rounded())
                    }
                    return channel(5) << 16 | channel(3) << 8 | channel(1)
                }
            }
        }

        // Sample across the ribbon, including the blended center of complementary pairs.
        package var contrastingInk: UInt32 {
            let stops = colors
            func linear(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            // Sample the diagonal base and the vertical third-color overlay in tile coordinates.
            let samples = [0.25, 0.5, 0.75]
            var total = 0.0
            for y in samples {
                for x in samples {
                    let diagonal = (x + y) / 2
                    func channel(_ shift: Int) -> Double {
                        func component(_ color: UInt32) -> Double { Double((color >> shift) & 255) / 255 }
                        let first = component(stops[0])
                        let second = stops.count > 1 ? component(stops[1]) : first
                        let base = first + (second - first) * diagonal
                        return linear(stops.count == 3 ? base + (component(stops[2]) - base) * y : base)
                    }
                    total += 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
                }
            }
            let luminance = total / Double(samples.count * samples.count)
            return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05) ? 0 : 0xFFFFFF
        }
    }

    package var ribbon: AppIconPreset
    package var style: Style = .fold
    /// Nil preserves the original multicolor ribbon.
    package var tint: UInt32?
    package private(set) var background: Background

    package init(_ preset: AppIconPreset) {
        ribbon = preset
        background = .preset(preset)
    }

    package var ink: UInt32 { tint ?? ribbon.ink }
    package var isValid: Bool { background.isValid && ink <= 0xFFFFFF }

    package mutating func setBackground(_ next: Background) {
        guard next.isValid, next != background else { return }
        background = next
        if (ink == 0 || ink == 0xFFFFFF), ink != next.contrastingInk {
            tint = next.contrastingInk
        }
    }
}

extension AppIconDesign {
    package enum Target { case tint, background }

    package struct Palette {
        package var wheel: SpaceGradient
        package var brightness: Double
        package var count: Int

        package init(rgb: UInt32, previous: SpaceGradient? = nil) {
            let r = Double((rgb >> 16) & 255)
            let g = Double((rgb >> 8) & 255)
            let b = Double(rgb & 255)
            let high = max(r, g, b)
            let delta = high - min(r, g, b)
            let hue: Double?
            if delta == 0 {
                hue = nil
            } else if high == r {
                hue = (g - b) / (6 * delta)
            } else if high == g {
                hue = (2 + (b - r) / delta) / 6
            } else {
                hue = (4 + (r - g) / delta) / 6
            }
            wheel = (previous ?? SpaceGradient()).settingColorCount(1)
            wheel.moveColor(at: 0, to: hue, saturation: high == 0 ? previous?.saturation ?? 0 : delta / high)
            brightness = high / 255
            count = 1
        }

        package init(_ background: Background, previous: SpaceGradient?) {
            self.init(rgb: background.colors[0], previous: previous)
            if case .gradient(let gradient, let value) = background {
                wheel = gradient
                brightness = value
                count = gradient.hasThirdColor ? 3 : 2
            }
        }

        package mutating func setCount(_ next: Int) {
            guard (1...3).contains(next) else { return }
            if count == 1 && next > 1 {
                if wheel.saturation < 0.15 { wheel.moveColor(at: 0, saturation: 0.7) }
                brightness = max(brightness, 0.7)
            }
            count = next
            wheel = wheel.settingColorCount(next)
        }
    }

    package mutating func apply(_ palette: Palette, to target: Target) {
        guard (0...1).contains(palette.brightness), palette.wheel.isValid else { return }
        let gradient = Background.gradient(palette.wheel, brightness: palette.brightness)
        switch target {
        case .tint: tint = gradient.colors[0]
        case .background: setBackground(palette.count == 1 ? .solid(gradient.colors[0]) : gradient)
        }
    }

    package static func parseHex(_ input: String) -> UInt32? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.dropFirst(text.hasPrefix("#") ? 1 : 0)
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(digits, radix: 16)
    }
}
