import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarControlsTests: XCTestCase {
    func testSpaceSlideMovesOnePaneWidthInEitherDirectionEvenWhenSkippingSpaces() throws {
        let profile = UUID()
        let spaces = (1...4).map { AvenSpace(name: "Space \($0)", profileID: profile) }
        let adjacent = try XCTUnwrap(SidebarSpaceSlide(from: spaces[0].id, to: spaces[1].id, in: spaces))
        let skipped = try XCTUnwrap(SidebarSpaceSlide(from: spaces[0].id, to: spaces[3].id, in: spaces))
        let backwards = try XCTUnwrap(SidebarSpaceSlide(from: spaces[3].id, to: spaces[0].id, in: spaces))

        XCTAssertEqual(adjacent.incomingOffset(width: 320), 320)
        XCTAssertEqual(skipped.incomingOffset(width: 320), 320)
        XCTAssertEqual(backwards.incomingOffset(width: 320), -320)
        XCTAssertNil(SidebarSpaceSlide(from: spaces[0].id, to: spaces[0].id, in: spaces))
    }

    @MainActor
    func testHiddenControlsKeepTheirLayoutButDrawOnlyWhileRevealed() throws {
        let hidden = control(hovered: false)
        let shown = control(hovered: true)
        XCTAssertEqual(NSHostingView(rootView: hidden).fittingSize, NSHostingView(rootView: shown).fittingSize)
        XCTAssertEqual(try brightness(hidden), 1, accuracy: 0.01)
        XCTAssertEqual(try brightness(shown), 0, accuracy: 0.01)
    }

    @MainActor
    func testOpenPresentationKeepsItsControlVisibleOutsideTheSidebar() throws {
        XCTAssertEqual(try brightness(control(hovered: false, presented: true)), 0, accuracy: 0.01)
        XCTAssertEqual(try brightness(control(hovered: false, presented: false)), 1, accuracy: 0.01)
    }

    @MainActor
    func testCollapsingControlReleasesItsWidthOnlyWhileHidden() {
        let hidden = control(hovered: false, collapseWidth: true)
        let shown = control(hovered: true, collapseWidth: true)
        let presented = control(hovered: false, presented: true, collapseWidth: true)
        XCTAssertEqual(NSHostingView(rootView: hidden).fittingSize, NSSize(width: 0, height: 28))
        XCTAssertEqual(NSHostingView(rootView: shown).fittingSize, NSSize(width: 28, height: 28))
        XCTAssertEqual(NSHostingView(rootView: presented).fittingSize, NSSize(width: 28, height: 28))
    }

    @MainActor
    func testClearDividerKeepsItsHeightWhenTheLabelIsCollapsed() {
        func divider(hovered: Bool) -> some View {
            HStack(spacing: 0) {
                Rectangle().frame(height: 0.5)
                Button {
                } label: {
                    Label("Clear", systemImage: "arrow.down").font(.system(size: 10, weight: .medium))
                        .lineLimit(1).padding(.horizontal, 10).frame(height: 20).contentShape(Rectangle())
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .padding(.leading, 8)
                .modifier(SidebarSecondaryControl(collapseWidth: true))
            }
            .frame(width: 260)
            .environment(\.sidebarControlsVisible, hovered)
            .transaction { $0.disablesAnimations = true }
        }
        let hidden = NSHostingView(rootView: divider(hovered: false)).fittingSize
        let shown = NSHostingView(rootView: divider(hovered: true)).fittingSize
        XCTAssertEqual(hidden.height, shown.height)
        XCTAssertEqual(shown.height, 20)
    }

    @MainActor
    private func control(hovered: Bool, presented: Bool = false, collapseWidth: Bool = false) -> some View {
        Button {
        } label: {
            Color.black.frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .modifier(SidebarSecondaryControl(presented: presented, collapseWidth: collapseWidth))
        .environment(\.sidebarControlsVisible, hovered)
        .transaction { $0.disablesAnimations = true }
        .background(.white)
    }

    @MainActor
    private func brightness<Content: View>(_ content: Content) throws -> CGFloat {
        let host = NSHostingView(rootView: content)
        XCTAssertEqual(host.fittingSize, NSSize(width: 28, height: 28))
        host.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let scale = image.pixelsWide / 28
        return try XCTUnwrap(image.colorAt(x: 14 * scale, y: 14 * scale)?.usingColorSpace(.sRGB)).redComponent
    }
}
