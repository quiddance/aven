import AvenCore
import AvenCoreDesktopBridge
import Foundation
import XCTest

final class SpaceGradientResolverTests: XCTestCase {
    private struct Preview: Equatable {
        var primary = -1.0
        var second = -1.0
        var third = -1.0
        var spread = -1.0
        var saturation = -1.0

        mutating func resolve(
            _ count: Int32, hue: Double = 0.875, spread: Double = 0.25, saturation: Double = 0.5,
            handle: Int32 = -1, to angle: Double = 0, requestedSaturation: Double = 0
        ) -> Int32 {
            resolveSpaceGradient(
                count, hue, spread, saturation, handle, angle, requestedSaturation,
                &primary, &second, &third, &self.spread, &self.saturation)
        }
    }

    func testColorCountsPreserveSpacingAndClearUnusedStops() {
        var preview = Preview()
        XCTAssertEqual(preview.resolve(3), 1)
        XCTAssertEqual(
            preview, Preview(primary: 0.875, second: 0.25, third: 0.5, spread: 0.25, saturation: 0.5))
        XCTAssertEqual(preview.resolve(2), 1)
        XCTAssertEqual(
            preview, Preview(primary: 0.875, second: 0.375, third: 0, spread: 0.25, saturation: 0.5))
        XCTAssertEqual(preview.resolve(1), 1)
        XCTAssertEqual(preview, Preview(primary: 0.875, second: 0, third: 0, spread: 0.25, saturation: 0.5))
    }

    func testPrimaryWrapsAndClampsWhileSideHandlesOnlyChangeSpacing() {
        var preview = Preview()
        XCTAssertEqual(preview.resolve(1, handle: 0, to: -0.25, requestedSaturation: -0.2), 1)
        XCTAssertEqual(preview.primary, 0.75)
        XCTAssertEqual(preview.saturation, 0)
        XCTAssertEqual(preview.resolve(2, handle: 0, to: 1.125, requestedSaturation: 1.2), 1)
        XCTAssertEqual(preview.primary, 0.125)
        XCTAssertEqual(preview.second, 0.625)
        XCTAssertEqual(preview.saturation, 1)

        XCTAssertEqual(preview.resolve(3, handle: 1, to: 0.375), 1)
        XCTAssertEqual(preview.spread, SpaceGradient.spreadRange.lowerBound)
        XCTAssertEqual(preview.resolve(3, handle: 2, to: 0.625), 1)
        XCTAssertEqual(preview.spread, SpaceGradient.spreadRange.upperBound)
        XCTAssertEqual(preview.primary, 0.875)
        XCTAssertEqual(preview.saturation, 0.5)
        XCTAssertEqual(preview.second, 0.195, accuracy: 1e-12)
        XCTAssertEqual(preview.third, 0.555, accuracy: 1e-12)
    }

    func testPreviewMatchesTheSavedGradientWithOpacityAndGrain() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let workspace = Workspace()
        let space = workspace.spaces[0]
        try JSONEncoder().encode(workspace).write(to: file)
        let handle = try XCTUnwrap(openWorkspace(file.path, nil, nil))
        defer { closeWorkspace(handle) }
        var preview = Preview()
        XCTAssertEqual(preview.resolve(3, handle: 1, to: 0.3125), 1)
        XCTAssertEqual(
            editSpaceStyle(
                handle, space.id.uuidString, space.name, space.symbol, nil, 2, 0.45, 0.3, 3,
                preview.primary, preview.spread, preview.saturation, nil), 0)
        let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
        let theme = try XCTUnwrap(saved.spaces.first?.theme)
        XCTAssertEqual(theme.gradient?.hues, [preview.primary, preview.second, preview.third])
        XCTAssertEqual(theme.gradient?.saturation, preview.saturation)
        XCTAssertEqual(theme.opacity, 0.45)
        XCTAssertEqual(theme.grain, 0.3)
    }

    func testRejectedInputLeavesAllOutputsUntouched() {
        var preview = Preview()
        for (count, handle) in [(0, -1), (4, -1), (1, 1), (2, 1), (3, -2), (3, 3)] {
            XCTAssertEqual(preview.resolve(Int32(count), handle: Int32(handle)), 0)
        }
        XCTAssertEqual(preview.resolve(3, handle: 2, to: 0.875), 0)
        XCTAssertEqual(preview.resolve(3, hue: .nan), 0)
        XCTAssertEqual(preview.resolve(3, spread: .infinity), 0)
        XCTAssertEqual(preview.resolve(3, saturation: -.infinity), 0)
        XCTAssertEqual(preview.resolve(3, handle: 0, to: .nan), 0)
        XCTAssertEqual(preview.resolve(3, handle: 0, requestedSaturation: .nan), 0)
        XCTAssertEqual(
            resolveSpaceGradient(
                3, 0.875, 0.25, 0.5, -1, 0, 0,
                &preview.primary, &preview.second, &preview.third, &preview.spread, nil), 0)
        XCTAssertEqual(preview, Preview())
    }
}
