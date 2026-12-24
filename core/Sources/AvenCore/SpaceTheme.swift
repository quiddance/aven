import Foundation

public struct SpaceTheme: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Sendable {
        case automatic, light, dark
    }

    public var appearance: Appearance = .automatic
    public var gradient: SpaceGradient?
    public var opacity: Double?
    public var grain: Double?

    public init() {}

    package var isValid: Bool {
        (gradient?.isValid ?? true) && (opacity.map { (0...1).contains($0) } ?? true)
            && (grain.map { (0...1).contains($0) } ?? true)
    }
}

public struct SpaceGradient: Codable, Equatable, Sendable {
    public static let spreadRange = 0.10...0.36
    private static let defaultSaturation = 0.70
    public private(set) var hue: Double
    public private(set) var spread: Double
    public var hasThirdColor: Bool
    private var primarySaturation: Double?

    public init(hue: Double = 0.61, spread: Double = 1 / 3, hasThirdColor: Bool = false) {
        self.hue = hue.isFinite ? Self.wrap(hue) : 0.61
        self.spread =
            spread.isFinite ? min(max(spread, Self.spreadRange.lowerBound), Self.spreadRange.upperBound) : 1 / 3
        self.hasThirdColor = hasThirdColor
    }

    public var hues: [Double] {
        let opposite = hue + 0.5
        return hasThirdColor
            ? [hue, Self.wrap(opposite - spread / 2), Self.wrap(opposite + spread / 2)]
            : [hue, Self.wrap(opposite)]
    }

    public var saturation: Double { primarySaturation ?? Self.defaultSaturation }

    /// Returns whether the wheel accepted the input, including a move onto the current position.
    @discardableResult
    public mutating func moveColor(at index: Int, to hue: Double? = nil, saturation: Double? = nil) -> Bool {
        guard (0..<(hasThirdColor ? 3 : 2)).contains(index) else { return false }
        if index == 0, let saturation, saturation.isFinite {
            let next = min(max(saturation, 0), 1)
            primarySaturation = next == Self.defaultSaturation ? nil : next
        }

        guard let hue, hue.isFinite else { return index == 0 && saturation?.isFinite == true }
        if index == 0 {
            self.hue = Self.wrap(hue)
            return true
        }
        guard hasThirdColor else { return false }
        let offset = Self.wrap(hue - self.hue) - 0.5
        guard abs(offset) < 0.33 else { return false }
        let next = (index == 1 ? -offset : offset) * 2
        spread = min(max(next, Self.spreadRange.lowerBound), Self.spreadRange.upperBound)
        return true
    }

    private static func wrap(_ hue: Double) -> Double {
        // A small negative angle can round up to a full turn, outside the persisted range.
        let wrapped = hue - floor(hue)
        return wrapped == 1 ? 0 : wrapped
    }

    package var isValid: Bool {
        (0..<1).contains(hue) && Self.spreadRange.contains(spread) && (0...1).contains(saturation)
    }
}
