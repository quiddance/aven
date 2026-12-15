import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class PageFindBarTests: XCTestCase {
    @MainActor
    func testFindCountContrastAndPlacementOverLightAndDarkPages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer {
            store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
        store.navigate("https://example.test/find")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        store.pages[id] = page
        store.findQuery = "product"
        page.findActiveMatch = 1
        page.findMatchCount = 5
        for scheme in [ColorScheme.light, .dark] {
            for width in [300, 640] {
                let backdrop = scheme == .dark ? Color.white : Color.black
                let renderer = ImageRenderer(
                    content: backdrop.frame(width: CGFloat(width), height: 100)
                        .overlay(alignment: .topTrailing) { PageFindBar(store: store) }
                        .environment(\.colorScheme, scheme))
                renderer.scale = 2
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                func brightness(_ x: Int, _ y: Int) throws -> CGFloat {
                    let color = try XCTUnwrap(image.colorAt(x: image.pixelsWide - x, y: y)?.usingColorSpace(.sRGB))
                    let value = color.redComponent
                    return value < 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                }
                let surface = try brightness(160, 40)
                XCTAssertGreaterThan(abs(surface - (try brightness(160, 16))), 0.5)
                XCTAssertGreaterThan(abs(surface - (try brightness(16, 64))), 0.5)
                // Sample the result text between the field and the three fixed-width buttons.
                var contrast: CGFloat = 1
                for x in 250..<312 {
                    for y in 50..<78 {
                        let ink = try brightness(x, y)
                        contrast = max(contrast, (max(ink, surface) + 0.05) / (min(ink, surface) + 0.05))
                    }
                }
                XCTAssertGreaterThan(contrast, 4.5)
            }
        }
    }
}
