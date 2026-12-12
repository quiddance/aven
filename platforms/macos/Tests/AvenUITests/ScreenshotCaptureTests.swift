import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class ScreenshotCaptureTests: XCTestCase {
    func testCaptureRectUsesTheWebPaneOriginWhenDevToolsAreDocked() {
        let pane = CGRect(x: 260, y: 30, width: 800, height: 500)
        let region = CGRect(x: 0.125, y: 0.2, width: 0.5, height: 0.4)
        XCTAssertEqual(captureRect(region, in: pane), CGRect(x: 360, y: 130, width: 400, height: 200))
        XCTAssertEqual(captureRect(region, in: .null), .zero)
    }

    @MainActor
    func testHueThumbIsVisibleOnTheFirstRenderInBothAppearances() throws {
        for appearance in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(
                content: ScreenshotHueSlider(hue: .constant(0.69))
                    .frame(width: 216)
                    .background(.black)
                    .environment(\.colorScheme, appearance))
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let thumb = try XCTUnwrap(image.colorAt(x: 146, y: 13)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(thumb.redComponent, 0.9)
            XCTAssertGreaterThan(thumb.greenComponent, 0.9)
            XCTAssertGreaterThan(thumb.blueComponent, 0.9)
        }
    }

    @MainActor
    func testMissingWallpaperUsesOneCachedDisplayImageAndRejectsAmbiguity() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("missing.jpg")
        let renderer = ImageRenderer(content: Color.orange.frame(width: 12, height: 8))
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        let data = try XCTUnwrap(image.representation(using: .bmp, properties: [:]))
        try data.write(to: directory.appendingPathComponent("first-3456-2234-0-cached.bmp"))
        try data.write(to: directory.appendingPathComponent("other-1920-1080-0-cached.bmp"))

        let resolved = await ScreenshotWallpaper.load(source: source, cache: directory, width: 3456, height: 2234)
        XCTAssertEqual(resolved?.width, 12)
        XCTAssertEqual(resolved?.height, 8)
        try data.write(to: directory.appendingPathComponent("second-3456-2234-0-cached.bmp"))
        let ambiguous = await ScreenshotWallpaper.load(source: source, cache: directory, width: 3456, height: 2234)
        XCTAssertNil(ambiguous)
    }
}
