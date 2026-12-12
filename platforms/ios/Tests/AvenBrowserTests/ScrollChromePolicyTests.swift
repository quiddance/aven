import AvenBrowser
import Foundation
import XCTest

final class ScrollChromePolicyTests: XCTestCase {
    func testVerticalThresholdAndReversal() {
        var policy = ScrollChromePolicy()
        XCTAssertNil(policy.change(to: CGPoint(x: 1, y: -13), canCollapse: true, atTop: false))
        XCTAssertEqual(policy.change(to: CGPoint(x: 1, y: -25), canCollapse: true, atTop: false), false)
        XCTAssertNil(policy.change(to: CGPoint(x: 1, y: -14), canCollapse: true, atTop: false))
        XCTAssertNil(policy.change(to: CGPoint(x: 1, y: -17), canCollapse: true, atTop: false))
        XCTAssertNil(policy.change(to: CGPoint(x: 1, y: -1), canCollapse: true, atTop: false))
        XCTAssertEqual(policy.change(to: CGPoint(x: 1, y: 8), canCollapse: true, atTop: false), true)
    }

    func testHorizontalAndNonScrollableGesturesLeaveChromeAlone() {
        var policy = ScrollChromePolicy()
        XCTAssertNil(policy.change(to: CGPoint(x: 65, y: -24), canCollapse: true, atTop: false))
        XCTAssertNil(policy.change(to: CGPoint(x: 65, y: -49), canCollapse: false, atTop: true))
        XCTAssertEqual(policy.change(to: CGPoint(x: 65, y: -46), canCollapse: false, atTop: true), true)
        policy.reset(at: CGPoint(x: 2, y: -30))
        XCTAssertNil(policy.change(to: CGPoint(x: 2, y: -45), canCollapse: true, atTop: false))
    }

    func testBadgeUsesOnlyTheWebOriginHost() {
        XCTAssertEqual(
            ScrollChromePolicy.displayHost(for: URL(string: "https://name:secret@example.test:443/path?q=1")),
            "example.test")
        XCTAssertNil(ScrollChromePolicy.displayHost(for: URL(string: "about:blank")))
        XCTAssertNil(ScrollChromePolicy.displayHost(for: URL(string: "file:///private/local.html")))
    }
}
