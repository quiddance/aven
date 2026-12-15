import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class BrowserEmptyStateTests: XCTestCase {
    @MainActor
    func testPlaneFitsThePageAndLeavesTheSpaceBackgroundVisible() throws {
        for scheme in [ColorScheme.light, .dark] {
            for width in [200, 640] {
                let image = try render(width: width, scheme: scheme)
                // Measure the illustrated disc separately from the heading and button below it.
                let column = try (0..<image.pixelsHigh).map { y in
                    try XCTUnwrap(image.colorAt(x: width / 2, y: y)).alphaComponent
                }
                let top = try XCTUnwrap(column.firstIndex { $0 > 0.5 })
                let bottom = try XCTUnwrap(column[top...].firstIndex { $0 < 0.5 })
                let expectedHeight = 174 * min(1, CGFloat(width - 24) / 304)
                XCTAssertEqual(CGFloat(bottom - top), expectedHeight, accuracy: 2)
                let sky = try XCTUnwrap(image.colorAt(x: width / 2, y: top + 10)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(sky.blueComponent - sky.redComponent, 0.1)
                let heading = try XCTUnwrap(column[bottom...].firstIndex { $0 > 0.5 })
                XCTAssertLessThan(heading - bottom, 42)
                XCTAssertEqual(image.colorAt(x: 4, y: (top + bottom) / 2)?.alphaComponent, 0)
                if let output = ProcessInfo.processInfo.environment["AVEN_GLANCE_ARTWORK_OUTPUT"] {
                    let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    try data.write(
                        to: URL(fileURLWithPath: output).appendingPathComponent("main-\(scheme)-\(width).png"))
                }
            }
        }
    }

    @MainActor
    func testPrivateAndPreviewWindowsKeepTheirOwnEmptyStates() throws {
        for preview in [true, false] {
            let image = try render(width: 640, scheme: .dark, preview: preview, isPrivate: !preview)
            XCTAssertEqual(image.colorAt(x: 320, y: 170)?.alphaComponent, 0)
        }
    }

    @MainActor
    private func render(width: Int, scheme: ColorScheme, preview: Bool = false, isPrivate: Bool = false) throws
        -> NSBitmapImageRep
    {
        let renderer = ImageRenderer(
            content: BrowserEmptyState(
                preview: preview, isPrivate: isPrivate, newTabTitle: "Search or enter a URL (⌘T)", openNewTab: {}
            )
            .frame(width: CGFloat(width), height: 520)
            .environment(\.colorScheme, scheme))
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
    }
}
