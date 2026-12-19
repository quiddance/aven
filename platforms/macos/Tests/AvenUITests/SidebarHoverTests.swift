import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarHoverTests: XCTestCase {
    @MainActor
    func testSpaceEditorKeepsTemporarySidebarUntilDismissal() {
        let id = UUID()
        for kind in [SpaceSheet.theme, .edit] {
            var editor: SpaceEditorPresentation? = SpaceEditorPresentation(
                spaceID: id, kind: kind, pinned: false, revealed: true)
            XCTAssertTrue(editor?.holdsSidebar == true)
            editor = nil
            XCTAssertFalse(editor?.holdsSidebar == true)
        }
        // Losing hover during the context menu handoff must not hide the theme preview.
        XCTAssertTrue(SpaceEditorPresentation(spaceID: id, kind: .theme, pinned: false, revealed: false).holdsSidebar)
        XCTAssertFalse(SpaceEditorPresentation(spaceID: id, kind: .edit, pinned: false, revealed: false).holdsSidebar)
        XCTAssertFalse(SpaceEditorPresentation(spaceID: id, kind: .theme, pinned: true, revealed: true).holdsSidebar)
    }

    @MainActor
    func testDeveloperStripesAreSubtleAndClippedInBothColorSchemes() throws {
        for scheme in [ColorScheme.light, .dark] {
            let background: Color = scheme == .light ? .white : .black
            let renderer = ImageRenderer(
                content: SidebarDeveloperStripes(radius: 11)
                    .frame(width: 80, height: 37)
                    .background(background)
                    .environment(\.colorScheme, scheme))
            renderer.scale = 1
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let base: CGFloat = scheme == .light ? 1 : 0
            let contrast = try (20..<42).map { abs(try brightness(image, x: $0, y: 18) - base) }
            XCTAssertGreaterThan(contrast.max() ?? 0, 0.02)
            XCTAssertLessThan(contrast.max() ?? 1, 0.12)
            for x in 0..<4 {
                XCTAssertEqual(try brightness(image, x: x, y: 0), base, accuracy: 0.01)
            }
        }
    }

    @MainActor
    func testSuppressedHoverDoesNotDrawTheButtonHighlight() throws {
        let suppressed = try render(enabled: false)
        let normal = try render(enabled: true)
        XCTAssertEqual(try brightness(suppressed, x: 20, y: 20), 1, accuracy: 0.01)
        XCTAssertLessThan(try brightness(normal, x: 20, y: 20), 0.95)
    }

    @MainActor
    func testReturnControlCanKeepItsRightEdgeSquare() throws {
        let image = try render(enabled: true, trailingRadius: 0)
        XCTAssertEqual(try brightness(image, x: 1, y: 1), 1, accuracy: 0.01)
        XCTAssertLessThan(try brightness(image, x: 38, y: 1), 0.95)
    }

    @MainActor
    private func render(enabled: Bool, trailingRadius: CGFloat? = nil) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(
            content: Color.clear.frame(width: 40, height: 40)
                .modifier(SidebarHover(radius: 12, trailingRadius: trailingRadius, pressed: true))
                .background(.white)
                .environment(\.colorScheme, .light)
                .environment(\.sidebarHoverEnabled, enabled))
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
    }

    private func brightness(_ image: NSBitmapImageRep, x: Int, y: Int) throws -> CGFloat {
        try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)).redComponent
    }
}
