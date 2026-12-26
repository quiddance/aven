import AvenCoreDesktopBridge
import XCTest

final class DesktopSidebarScrollTests: XCTestCase {
    func testWindowAndSpaceLifetime() {
        let first = desktopSidebarScrollCreate()
        let second = desktopSidebarScrollCreate()
        defer {
            desktopSidebarScrollDestroy(first)
            desktopSidebarScrollDestroy(second)
        }
        desktopSidebarScrollSave(first, "a", 523.25)
        desktopSidebarScrollSave(first, "b", 197)
        XCTAssertEqual(desktopSidebarScrollRestore(second, "a", 900), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(first, "a", 220), 220)
        XCTAssertEqual(desktopSidebarScrollRestore(first, "a", 0), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(first, "a", 900), 523.25)
        desktopSidebarScrollSave(first, "a", 0)
        XCTAssertEqual(desktopSidebarScrollRestore(first, "a", 900), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(first, "b", 900), 197)
    }

    func testInvalidGeometryAndMissingScope() {
        let window = desktopSidebarScrollCreate()
        defer { desktopSidebarScrollDestroy(window) }
        desktopSidebarScrollSave(window, "a", 40)
        desktopSidebarScrollSave(window, "a", .nan)
        desktopSidebarScrollSave(window, "a", .infinity)
        desktopSidebarScrollSave(window, "", 42)
        XCTAssertEqual(desktopSidebarScrollRestore(nil, "a", 90), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(window, nil, 90), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(window, "", 90), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(window, "a", .nan), 0)
        XCTAssertEqual(desktopSidebarScrollRestore(window, "a", 90), 40)
        desktopSidebarScrollSave(window, "a", -1)
        XCTAssertEqual(desktopSidebarScrollRestore(window, "a", 90), 0)
    }
}
