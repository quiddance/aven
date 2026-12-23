#if AVEN_FOLIO
    import AppKit
    import SwiftUI
    import XCTest

    @testable import AvenUI

    final class FolioEmptyStateTests: XCTestCase {
        @MainActor
        func testIllustrationFitsAndAdaptsToAppearance() throws {
            for scheme in [ColorScheme.light, .dark] {
                for width in [200, 640] {
                    let view = FolioEmptyState(hasFolios: width == 200) {
                        Button("New Folio") {}
                    }
                    .frame(width: CGFloat(width), height: 440)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    let column = try (0..<image.pixelsHigh).map { y in
                        try XCTUnwrap(image.colorAt(x: width, y: y)?.usingColorSpace(.sRGB))
                    }
                    let top = try XCTUnwrap(column.firstIndex { $0.alphaComponent > 0.5 })
                    let bottom = try XCTUnwrap(column[top...].firstIndex { $0.alphaComponent < 0.5 })
                    XCTAssertEqual(CGFloat(bottom - top), 348 * min(1, CGFloat(width - 24) / 304), accuracy: 3)
                    let sky = column[top + 10]
                    XCTAssertGreaterThan(sky.blueComponent - sky.redComponent, 0.1)
                    XCTAssertEqual(sky.redComponent < 0.3, scheme == .dark)
                    XCTAssertEqual(image.colorAt(x: 4, y: (top + bottom) / 2)?.alphaComponent, 0)
                    if let output = ProcessInfo.processInfo.environment["AVEN_GLANCE_ARTWORK_OUTPUT"] {
                        let preview = ImageRenderer(
                            content: view.background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.96)))
                        preview.scale = 2
                        let capture = NSBitmapImageRep(cgImage: try XCTUnwrap(preview.cgImage))
                        let png = try XCTUnwrap(capture.representation(using: .png, properties: [:]))
                        try png.write(
                            to: URL(fileURLWithPath: output).appendingPathComponent("folio-\(scheme)-\(width).png"))
                    }
                }
            }
        }
    }
#endif
