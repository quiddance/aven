import XCTest

@testable import AvenKit

final class SpaceThemeTests: XCTestCase {
    func testGradientRotationAndComplementarySpread() {
        var gradient = SpaceGradient(hue: 0.91, spread: 0.20, hasThirdColor: true)
        gradient.moveColor(at: 0, to: 1.05)
        for (actual, expected) in zip(gradient.hues, [0.05, 0.45, 0.65]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        gradient.moveColor(at: 2, to: 0.71)
        XCTAssertEqual(gradient.hues[1], 0.39, accuracy: 0.001)
        XCTAssertEqual(gradient.hues[2], 0.71, accuracy: 0.001)
        gradient.moveColor(at: 1, to: 0.55)
        XCTAssertEqual(gradient.spread, SpaceGradient.spreadRange.lowerBound, accuracy: 0.001)
        gradient.hasThirdColor = false
        XCTAssertEqual(gradient.hues[1], 0.55, accuracy: 0.001)
        gradient.moveColor(at: 1, to: 0.60)
        XCTAssertEqual(gradient.hues[1], 0.55, accuracy: 0.001)
        gradient.moveColor(at: 0, to: 0.8)
        XCTAssertEqual(gradient.hues[1], 0.30, accuracy: 0.001)
        gradient.hasThirdColor = true
        XCTAssertEqual(gradient.hues[1], 0.25, accuracy: 0.001)
        XCTAssertEqual(gradient.hues[2], 0.35, accuracy: 0.001)
    }

    func testOnlyThePrimaryHandleChangesSharedSaturation() throws {
        let legacy = Data(#"{"hue":0.61,"spread":0.2,"hasThirdColor":true}"#.utf8)
        var gradient = try JSONDecoder().decode(SpaceGradient.self, from: legacy)
        let hues = gradient.hues
        XCTAssertEqual(gradient.saturation, 0.7)
        gradient.moveColor(at: 0, saturation: -0.2)
        XCTAssertEqual(gradient.saturation, 0)
        gradient.moveColor(at: 2, saturation: 0.25)
        XCTAssertEqual(gradient.saturation, 0)
        XCTAssertEqual(gradient.hues, hues)
        gradient.hasThirdColor = false
        gradient.moveColor(at: 0, saturation: 1.2)
        gradient.hasThirdColor = true
        XCTAssertEqual(gradient.saturation, 1)
    }

    @MainActor
    func testWorkspaceRoundTripAndSwitchToSolidKeepsBackdropSettings() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: state)
        var theme = SpaceTheme()
        var gradient = SpaceGradient(hasThirdColor: true)
        gradient.moveColor(at: 0, saturation: 0.25)
        theme.gradient = gradient
        theme.opacity = 0.7
        theme.grain = 0.4
        theme.appearance = .dark
        store.editSpace(
            store.space.id, name: store.space.name, symbol: store.space.symbol, themeColor: nil, theme: theme)
        XCTAssertEqual(try Workspace.load(from: state).spaces.first?.theme, theme)
        store.setSpaceTheme(store.space.id, color: "#6276B8")
        theme.gradient = nil
        let saved = try Workspace.load(from: state).spaces.first
        XCTAssertEqual(saved?.themeColor, "#6276B8")
        XCTAssertEqual(saved?.theme, theme)
    }
}
