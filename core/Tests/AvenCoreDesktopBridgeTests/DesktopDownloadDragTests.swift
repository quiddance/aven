import AvenCoreDesktopBridge
import XCTest

final class DesktopDownloadDragTests: XCTestCase {
    func testPerPagePublicationAndOverlappingWrites() {
        let index = desktopDownloadDragCreate()
        defer { desktopDownloadDragDestroy(index) }
        func update(_ action: Int32) -> UInt64 { desktopDownloadDrag(index, action, "profile:A", 0) }
        func current(_ page: UInt64) -> Bool { desktopDownloadDrag(index, 4, "profile:A", page) == 1 }
        let first = update(0)
        XCTAssertTrue(current(first))
        XCTAssertFalse(current(0))
        XCTAssertFalse(current(first + 1))
        _ = update(1)
        XCTAssertFalse(current(first))
        XCTAssertEqual(desktopDownloadDrag(index, 4, "profile:B", first), 1)
        _ = update(1)
        _ = update(2)
        XCTAssertFalse(current(update(2)))
        _ = update(1)
        XCTAssertFalse(current(update(3)))
        _ = update(1)
        let fresh = update(2)
        XCTAssertFalse(current(first))
        XCTAssertTrue(current(fresh))
        XCTAssertEqual(desktopDownloadDrag(nil, 4, "profile:A", fresh), 0)
    }
}
