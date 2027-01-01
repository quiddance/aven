import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class AppIconArtworkTests: XCTestCase {
    @MainActor
    func testRibbonCastsOneShadowBelowEveryStyle() throws {
        var design = AppIconDesign(.ivory)
        design.setBackground(.solid(0xFFFFFF))
        for style in AppIconDesign.Style.allCases {
            design.style = style
            let png = try AppIconArtwork(design: design).png()
            let image = try XCTUnwrap(NSBitmapImageRep(data: png))
            let shadow = try XCTUnwrap(image.colorAt(x: 270, y: 773))
            let clear = try XCTUnwrap(image.colorAt(x: 270, y: 824))
            XCTAssertLessThan(shadow.redComponent, clear.redComponent - 0.1, style.rawValue)
            XCTAssertEqual(clear.redComponent, 1, accuracy: 0.01)

            let preview = ImageRenderer(content: AppIconArtwork(design: design).frame(width: 256, height: 256))
            let scaled = NSBitmapImageRep(cgImage: try XCTUnwrap(preview.cgImage))
            let penumbra = try XCTUnwrap(scaled.colorAt(x: 67, y: 195))
            let original = try XCTUnwrap(image.colorAt(x: 270, y: 782))
            XCTAssertEqual(penumbra.redComponent, original.redComponent, accuracy: 0.04)
        }
    }

    @MainActor
    func testThirdColorOverlaysTheDiagonalFromTopToBottom() throws {
        var design = AppIconDesign(.ivory)
        var wheel = SpaceGradient(hue: 0)
        wheel.moveColor(at: 0, saturation: 1)
        design.setBackground(.gradient(wheel, brightness: 1))
        let pair = try XCTUnwrap(NSBitmapImageRep(data: AppIconArtwork(design: design, showRibbon: false).png()))
        let top = try XCTUnwrap(pair.colorAt(x: 506, y: 110))
        let bottom = try XCTUnwrap(pair.colorAt(x: 506, y: 918))
        XCTAssertEqual(top.redComponent, 0.75, accuracy: 0.02)
        XCTAssertEqual(bottom.redComponent, 0.25, accuracy: 0.02)

        wheel.hasThirdColor = true
        design.setBackground(.gradient(wheel, brightness: 1))
        XCTAssertEqual(design.background.colors, [0xFF0000, 0x00FF00, 0x0000FF])
        let image = try XCTUnwrap(NSBitmapImageRep(data: AppIconArtwork(design: design, showRibbon: false).png()))
        let upper = try XCTUnwrap(image.colorAt(x: 506, y: 110))
        XCTAssertEqual(upper.redComponent, top.redComponent, accuracy: 0.02)
        XCTAssertEqual(upper.greenComponent, 0.25, accuracy: 0.02)
        XCTAssertEqual(upper.blueComponent, 0, accuracy: 0.02)
        let left = try XCTUnwrap(image.colorAt(x: 307, y: 514))
        let right = try XCTUnwrap(image.colorAt(x: 705, y: 514))
        XCTAssertGreaterThan(left.redComponent, right.redComponent)
        XCTAssertEqual(left.blueComponent, right.blueComponent, accuracy: 0.01)
        let middle = try XCTUnwrap(image.colorAt(x: 506, y: 514))
        XCTAssertEqual(middle.redComponent, 0.25, accuracy: 0.02)
        XCTAssertEqual(middle.greenComponent, 0.25, accuracy: 0.02)
        XCTAssertEqual(middle.blueComponent, 0.50, accuracy: 0.02)
        for x in [360, 660] {
            let lower = try XCTUnwrap(image.colorAt(x: x, y: 918))
            XCTAssertEqual(lower.blueComponent, 1, accuracy: 0.02)
        }
    }

    @MainActor
    func testExportAndDockUseTheComposedPixels() throws {
        let domain = "dev.aven.icon-test." + UUID().uuidString
        defer {
            CFPreferencesSetAppValue("variant" as CFString, nil, domain as CFString)
            CFPreferencesAppSynchronize(domain as CFString)
        }
        var values = Set<Data>()
        for style in AppIconDesign.Style.allCases {
            var recipe = AppIconDesign(.ivory)
            recipe.style = style
            recipe.setBackground(.solid(0x14263F))
            recipe.tint = 0xFFFFFF
            let png = try AppIconArtwork(design: recipe).png()
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
            XCTAssertEqual(bitmap.pixelsWide, 1024)
            XCTAssertEqual(bitmap.pixelsHigh, 1024)
            XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
            let tile = try XCTUnwrap(bitmap.colorAt(x: 512, y: 180))
            XCTAssertEqual(tile.blueComponent, 63.0 / 255, accuracy: 0.02)
            let ribbon = try XCTUnwrap(bitmap.colorAt(x: 365, y: 500))
            XCTAssertGreaterThan(ribbon.redComponent, 0.95)
            let pixels = try XCTUnwrap(DockIconChoice.tilePixels(try XCTUnwrap(NSImage(data: png))))
            XCTAssertEqual(pixels.count, 256 * 256 * 4)
            let offset = (45 * 256 + 128) * 4
            XCTAssertEqual(Array(pixels[offset..<(offset + 4)]), [20, 38, 63, 255])
            XCTAssertTrue(values.insert(pixels).inserted)
            XCTAssertTrue(DockIconChoice.publish(pixels, domain: domain))
            XCTAssertEqual(CFPreferencesCopyAppValue("variant" as CFString, domain as CFString) as? Data, pixels)
        }
        XCTAssertTrue(DockIconChoice.publish("ivory", domain: domain))
        XCTAssertEqual(CFPreferencesCopyAppValue("variant" as CFString, domain as CFString) as? String, "ivory")
    }

    @MainActor
    func testSaveReplaceRelaunchAndFailedWrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: url)
        var recipe = AppIconDesign(.ember)
        for third in [false, true] {
            recipe.setBackground(.gradient(SpaceGradient(hasThirdColor: third), brightness: 0.7))
            let png = try AppIconArtwork(design: recipe).png()
            try store.saveAppIcon(.ember, custom: (recipe, png))
            XCTAssertEqual(try Data(contentsOf: store.customIconURL), png)
            XCTAssertEqual(try Workspace.load(from: url).preferences?.customIcon, recipe)
        }
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".png") }.count, 1)
        try store.saveAppIcon(.midnight)
        let restored = try Workspace.load(from: url)
        XCTAssertNil(restored.preferences?.customIcon)
        XCTAssertEqual(restored.preferences?.savedIcon, recipe)
        XCTAssertEqual(restored.preferences?.icon, "midnight")
        let original = try Data(contentsOf: store.customIconURL)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let next = AppIconDesign(.ivory)
        let png = try AppIconArtwork(design: next).png()
        XCTAssertThrowsError(try store.saveAppIcon(.ivory, custom: (next, png)))
        XCTAssertEqual(try Data(contentsOf: store.customIconURL), original)
        XCTAssertEqual(store.preferences.icon, "midnight")
        XCTAssertNil(store.preferences.customIcon)
    }
}
