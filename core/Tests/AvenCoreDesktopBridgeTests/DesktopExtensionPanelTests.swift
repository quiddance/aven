import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopExtensionPanelTests: XCTestCase {
    func testNativeOwnerAndActionIdentity() {
        XCTAssertEqual(desktopExtensionPanelToggle(nil, 1, 1, "a"), 0)
        XCTAssertEqual(desktopExtensionPanelToggle("", 1, 0, nil), 0)
        XCTAssertEqual(desktopExtensionPanelToggle("a", 0, 1, "a"), 0)
        XCTAssertEqual(desktopExtensionPanelToggle("a", 2, 0, nil), 0)
        XCTAssertEqual(desktopExtensionPanelToggle("a", 1, 0, nil), 1)
        XCTAssertEqual(desktopExtensionPanelToggle("a", 1, 0, "a"), 1)
        XCTAssertEqual(desktopExtensionPanelToggle("a", 1, 1, "b"), 1)
        XCTAssertEqual(desktopExtensionPanelToggle("a", 1, 1, "a"), 2)
    }
}
