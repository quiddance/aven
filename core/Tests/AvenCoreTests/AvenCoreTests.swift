import AvenCore
import Foundation
import XCTest

final class AvenCoreTests: XCTestCase {
    func testGradientNormalizesHueAndBoundsSpread() {
        let gradient = SpaceGradient(hue: -0.25, spread: 10, hasThirdColor: true)
        XCTAssertEqual(gradient.hue, 0.75)
        XCTAssertEqual(gradient.spread, SpaceGradient.spreadRange.upperBound)
        XCTAssertEqual(gradient.hues.count, 3)
    }

    func testGradientAcceptsOnlyMovableHandlesAndKeepsThePrimaryInRange() {
        var gradient = SpaceGradient(hue: 0.125, spread: 0.25)
        let pair = gradient
        XCTAssertFalse(gradient.moveColor(at: 1, to: 0.75))
        XCTAssertFalse(gradient.moveColor(at: -1, to: 0.5))
        XCTAssertEqual(gradient, pair)

        gradient.hasThirdColor = true
        XCTAssertFalse(gradient.moveColor(at: 1, to: gradient.hue))
        XCTAssertEqual(gradient.hues, [0.125, 0.5, 0.75])
        XCTAssertTrue(gradient.moveColor(at: 2, to: 0.75))
        XCTAssertTrue(gradient.moveColor(at: 0, saturation: 0.25))
        XCTAssertTrue(gradient.moveColor(at: 0, to: -Double.leastNormalMagnitude))
        XCTAssertEqual(gradient.hue, 0)
        XCTAssertEqual(gradient.saturation, 0.25)
        XCTAssertEqual(gradient.hues, [0, 0.375, 0.625])
    }

    func testWindowPlacementUsesLegacyWorkspaceEncoding() throws {
        let frame = WindowPlacement(x: 1.5, y: -2, width: 1024, height: 768)
        var workspace = Workspace()
        workspace.primaryWindowPlacement = frame
        let encoded = try JSONEncoder().encode(workspace)
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(values["primaryWindowFrame"] as? [[Double]], [[1.5, -2], [1024, 768]])
        XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: encoded), workspace)
    }

    func testInvalidShortcutSettingsLeaveTheWorkspaceAvailable() throws {
        let workspace = Workspace()
        let encoded = try JSONEncoder().encode(workspace)
        var values = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        values["shortcutOverrides"] = ["newTab": ["binding": ["key": "a", "modifiers": "invalid"]]]
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONSerialization.data(withJSONObject: values))
        XCTAssertEqual(restored, workspace)

        let defaultBinding = ShortcutBinding("t", modifiers: 1 << 20)
        let resolved = ShortcutCatalog.resolve(["newTab": ShortcutOverride(binding: nil)]) {
            $0 == .newTab ? [defaultBinding] : []
        }
        XCTAssertEqual(resolved[.newTab], [])
    }

    func testResultComparisonPreservesTheSubmittedDestination() throws {
        let original = try XCTUnwrap(URL(string: "https://example.test/page?utm_source=test&token=secret"))
        let equivalent = try XCTUnwrap(URL(string: "https://EXAMPLE.test:443/page?token=secret"))
        let tab = AvenTab(url: original)
        let results = CommandBarResult.matches(
            tabs: [tab], history: [], closedTabs: [], suggestions: [equivalent.absoluteString], excluding: [])
        XCTAssertEqual(results, [.tab(tab)])
        XCTAssertEqual(CommandBarResult.displayAddress(original), "https://example.test/page")
        XCTAssertEqual(
            NavigationInput.resolve(original.absoluteString, applicationForURL: { _ in nil }), .page(original))
    }
}
