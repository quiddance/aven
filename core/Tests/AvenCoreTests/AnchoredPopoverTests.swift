import Foundation
import XCTest

@testable import AvenCore

final class AnchoredPopoverTests: XCTestCase {
    func testLastEligibleWithHighestPriorityWinsAndOnlyExplicitPanelsConsume() {
        let hover = AnchoredPopover(hover: true)
        let click = AnchoredPopover(hover: false)
        let modal = AnchoredPopover(hover: false, priority: 1)
        XCTAssertTrue(hover.takesPrecedence(over: nil))
        XCTAssertFalse(hover.takesPrecedence(over: click))
        XCTAssertTrue(click.takesPrecedence(over: hover))
        XCTAssertTrue(click.takesPrecedence(over: click))
        XCTAssertFalse(click.takesPrecedence(over: modal))
        XCTAssertTrue(modal.takesPrecedence(over: click))
        XCTAssertTrue(modal.takesPrecedence(over: AnchoredPopover(hover: true, priority: 8)))
        XCTAssertTrue(click.consumesOutsidePress)
        XCTAssertFalse(hover.consumesOutsidePress)
        XCTAssertFalse(AnchoredPopover.handlesEscape(composing: true))
        XCTAssertTrue(AnchoredPopover.handlesEscape(composing: false))
    }

    func testFlipAllEdgesAndConstrainOversizedPanel() {
        let room = CGRect(x: 12, y: 12, width: 376, height: 276)
        let size = CGSize(width: 120, height: 80)
        let topLeft = CGRect(x: 12, y: 12, width: 40, height: 32)
        let bottomRight = CGRect(x: 348, y: 256, width: 40, height: 32)
        func placed(_ edge: AnchoredPopover.Edge, _ anchor: CGRect) -> CGRect {
            AnchoredPopover.frame(size: size, anchor: anchor, edge: edge, in: room)
        }
        XCTAssertEqual(placed(.leading, topLeft), CGRect(x: 60, y: 12, width: 120, height: 80))
        XCTAssertEqual(placed(.top, topLeft), CGRect(x: 12, y: 52, width: 120, height: 80))
        XCTAssertEqual(placed(.trailing, bottomRight), CGRect(x: 220, y: 208, width: 120, height: 80))
        XCTAssertEqual(placed(.bottom, bottomRight), CGRect(x: 268, y: 168, width: 120, height: 80))
        let wide = CGSize(width: 600, height: 640)
        XCTAssertEqual(AnchoredPopover.frame(size: wide, anchor: topLeft, edge: .trailing, in: room), room)
    }
}
