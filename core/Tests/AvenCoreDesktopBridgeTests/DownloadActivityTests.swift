import AvenCoreDesktopBridge
import Foundation
import XCTest

final class DownloadActivityTests: XCTestCase {
    func testAllTransfersContributeEvenOutsideTheTwelveRecentRows() {
        let received = [Int64](repeating: 1, count: 13)
        var totals = [Int64](repeating: 2, count: 13)
        var paused = [UInt8](repeating: 1, count: 13)
        var allPaused: Int32 = -1
        XCTAssertEqual(desktopDownloadsActivity(13, received, totals, paused, &allPaused), 0.5)
        XCTAssertEqual(allPaused, 1)
        totals[12] = 0
        XCTAssertEqual(desktopDownloadsActivity(13, received, totals, paused, &allPaused), -1)
        XCTAssertEqual(allPaused, 1)
        paused[12] = 0
        XCTAssertEqual(desktopDownloadsActivity(13, received, totals, paused, &allPaused), -1)
        XCTAssertEqual(allPaused, 0)
        totals[12] = 28
        XCTAssertEqual(desktopDownloadsActivity(13, received, totals, paused, &allPaused), 0.25)
        XCTAssertEqual(allPaused, 0)
        XCTAssertEqual(desktopDownloadsActivity(0, nil, nil, nil, &allPaused), -1)
        XCTAssertEqual(allPaused, 0)
    }

    func testAgeStartsAtTransferStart() throws {
        func age(_ now: Double) throws -> String {
            let label = try XCTUnwrap(desktopDownloadAge(1000, now))
            defer { disposeString(label) }
            return String(cString: label)
        }
        XCTAssertEqual(try age(1059), "Just now")
        XCTAssertNotEqual(try age(1060), "Just now")
        XCTAssertNil(desktopDownloadAge(.nan, 1060))
    }
}
