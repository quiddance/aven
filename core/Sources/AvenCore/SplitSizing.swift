import Foundation

public struct SplitSizing: Codable, Equatable, Sendable {
    public enum GridAxis: String, Codable, Sendable { case rows, columns }

    public var primary: Double
    public var secondary: Double
    public var tertiary: Double
    public var gridAxis: GridAxis?

    public init(primary: Double = 0.5, secondary: Double = 0.5, tertiary: Double = 0.5, gridAxis: GridAxis? = nil) {
        self.primary = primary
        self.secondary = secondary
        self.tertiary = tertiary
        self.gridAxis = gridAxis
    }

    public static func defaults(for layout: SplitLayout) -> Self {
        layout == .columns ? Self(primary: 1.0 / 3, secondary: 2.0 / 3) : Self()
    }

    public func isValid(for layout: SplitLayout) -> Bool {
        guard [primary, secondary, tertiary].allSatisfy({ $0.isFinite && $0 > 0 && $0 < 1 }) else { return false }
        if layout != .grid, gridAxis != nil { return false }
        if layout == .columns, primary >= secondary { return false }
        return layout != .grid || gridAxis != nil || self == Self()
    }

    public func normalized(for layout: SplitLayout) -> Self? {
        var value = self
        value.gridAxis = nil
        return value == Self.defaults(for: layout) ? nil : self
    }
}

extension AvenSpace {
    package mutating func resizeSplit(_ id: UUID, sizing: SplitSizing?) -> Bool {
        guard let index = splits.firstIndex(where: { $0.id == id }),
            sizing?.isValid(for: splits[index].layout) != false
        else { return false }
        splits[index].sizing = sizing?.normalized(for: splits[index].layout)
        return true
    }
}
