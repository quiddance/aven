import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPopoverTests: XCTestCase {
    func testPriorityAndComposition() {
        XCTAssertEqual(desktopPopoverPolicy(1, 0, 0), 5)
        XCTAssertEqual(desktopPopoverPolicy(1, 2, 0), 4)
        XCTAssertEqual(desktopPopoverPolicy(2, 1, 1), 3)
        XCTAssertEqual(desktopPopoverPolicy(3, 2, 0), 7)
        XCTAssertEqual(desktopPopoverPolicy(2, 3, 0), 6)
        XCTAssertEqual(desktopPopoverPolicy(4, 1, 0), 0)
    }

    func testInvalidOrInvisibleAnchorNeverPublishesAFrame() {
        let valid: [Double] = [480, 360, 400, 300, 40, 32, 240, 120]
        for (index, value) in [(0, 24.0), (1, .infinity), (2, 480), (3, -32), (4, 0), (5, -1), (6, 0), (7, -1)] {
            var data = valid
            data[index] = value
            let original = data
            XCTAssertEqual(desktopPopoverFrame(3, &data, 8), 0)
            XCTAssertEqual(data, original)
        }
        var data = valid
        XCTAssertEqual(desktopPopoverFrame(4, &data, 8), 0)
        XCTAssertEqual(desktopPopoverFrame(2, &data, 7), 0)
        XCTAssertEqual(desktopPopoverFrame(3, &data, 8), 1)
        XCTAssertEqual(Array(data.prefix(4)), [228, 172, 240, 120])
    }
}
