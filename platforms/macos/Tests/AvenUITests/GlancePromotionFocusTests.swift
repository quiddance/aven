import XCTest

@testable import AvenUI

final class GlancePromotionFocusTests: XCTestCase {
    @MainActor
    func testParkedBrowserGetsFocusBeforeGlanceIsDestroyed() async {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var frame = CGRect(x: 1439, y: -699, width: 900, height: 700)
        var actions: [String] = []
        let pending = GlancePromotionFocus.transfer(
            show: { actions.append("focus") },
            ready: { GlancePromotionFocus.isOnScreen(frame, screens: [screen]) },
            close: { actions.append("close") })
        XCTAssertEqual(actions, ["focus"])
        await Task.yield()
        XCTAssertEqual(actions, ["focus"])
        frame.origin = CGPoint(x: 10, y: 30)
        await pending?.value
        XCTAssertEqual(actions, ["focus", "close"])
    }

    @MainActor
    func testVisibleBrowserOnAnotherDisplayClosesGlanceImmediatelyAfterFocus() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -1280, y: 0, width: 1280, height: 720),
        ]
        let frame = CGRect(x: -1100, y: 20, width: 900, height: 680)
        var actions: [String] = []
        let pending = GlancePromotionFocus.transfer(
            show: { actions.append("focus") },
            ready: { GlancePromotionFocus.isOnScreen(frame, screens: screens) },
            close: { actions.append("close") })
        XCTAssertNil(pending)
        XCTAssertEqual(actions, ["focus", "close"])
    }

    @MainActor
    func testUnresponsiveManagerStillClosesOnceWithoutRetakingFocus() async {
        var actions: [String] = []
        let pending = GlancePromotionFocus.transfer(
            show: { actions.append("focus") }, ready: { false }, close: { actions.append("close") }, timeout: .zero)
        await pending?.value
        XCTAssertEqual(actions, ["focus", "close"])
    }
}
