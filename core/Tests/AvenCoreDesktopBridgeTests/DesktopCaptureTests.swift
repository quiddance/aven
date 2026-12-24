import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCaptureTests: XCTestCase {
    func testTicketRejectsInvalidSourcesAndExpiresWithThePane() throws {
        let tab = UUID().uuidString
        let profile = UUID().uuidString
        let url = "https://example.test/"
        let ticket = try XCTUnwrap(desktopCaptureCreate(tab, 7, profile, url, 1, 0, 0))
        defer { desktopCaptureDestroy(ticket) }
        XCTAssertEqual(desktopCaptureMatches(ticket, tab, 7, profile, url, 1, 0, 0), 1)
        XCTAssertEqual(desktopCaptureMatches(ticket, tab, 8, profile, url, 1, 0, 0), 0)
        XCTAssertEqual(desktopCaptureMatches(ticket, tab, 7, profile, url + "new", 1, 0, 0), 0)
        XCTAssertEqual(desktopCaptureMatches(ticket, tab, 7, profile, url, 0, 0, 0), 0)
        XCTAssertEqual(desktopCaptureMatches(ticket, tab, 7, profile, url, 1, 1, 0), 0)
        XCTAssertEqual(desktopCaptureMatches(ticket, tab, 7, profile, url, 1, 0, 1), 0)
        XCTAssertEqual(desktopCaptureMatches(nil, tab, 7, profile, url, 1, 0, 0), 0)
        XCTAssertNil(desktopCaptureCreate(nil, 7, profile, url, 1, 0, 0))
        XCTAssertNil(desktopCaptureCreate(tab, 0, profile, url, 1, 0, 0))
        XCTAssertNil(desktopCaptureCreate(tab, 7, "bad", url, 1, 0, 0))
        XCTAssertNil(desktopCaptureCreate(tab, 7, profile, "file:///tmp", 1, 0, 0))
        XCTAssertNil(desktopCaptureCreate(tab, 7, profile, url, -1, 0, 0))
        desktopCaptureDestroy(nil)
    }

    func testUnitGeometryRejectsOutOfBoundsEmptyAndNonfiniteValues() {
        XCTAssertEqual(desktopCaptureValidPoint(0, 1), 1)
        XCTAssertEqual(desktopCaptureValidPoint(1.1, 0), 0)
        XCTAssertEqual(desktopCaptureValidPoint(.nan, 1), 0)
        XCTAssertEqual(desktopCaptureValidRect(0, 0, 1, 1), 1)
        XCTAssertEqual(desktopCaptureValidRect(-0.1, 0, 0.5, 0.5), 0)
        XCTAssertEqual(desktopCaptureValidRect(0, 0.7, 0.5, 0.4), 0)
        XCTAssertEqual(desktopCaptureValidRect(0, 0, 1, 0), 0)
        XCTAssertEqual(desktopCaptureValidRect(0.5, 0.5, -0.2, 0.3), 0)
        XCTAssertEqual(desktopCaptureValidRect(0, 0, .infinity, 1), 0)
    }

    func testPointerResultsUseViewportUnitsAndLeaveOutputsUntouchedOnFailureOrClick() {
        var x = -1.0, y = -1.0, w = -1.0, h = -1.0
        XCTAssertEqual(desktopCapturePoint(40, 80, 20, 90, &x, &y), 1)
        XCTAssertEqual(desktopCapturePoint(40, 80, .nan, 0, &x, &y), 0)
        XCTAssertEqual(desktopCapturePoint(40, 80, 0, 0, &x, nil), 0)
        XCTAssertEqual(desktopCaptureDrag(40, 80, 1, 1, 3, 3, 0, &x, &y, &w, &h), 0)
        XCTAssertEqual(desktopCaptureDrag(40, 80, 1, 1, 3, 3, -1, &x, &y, &w, &h), -1)
        XCTAssertEqual(desktopCaptureDrag(40, 80, 1, 1, 3, 3, 1, &x, &y, &w, nil), -1)
        XCTAssertEqual([x, y, w, h], [0.5, 1, -1, -1])
        XCTAssertEqual(desktopCaptureDrag(40, 80, 10, 20, 11, 60, 1, &x, &y, &w, &h), 1)
        XCTAssertEqual([x, y, w, h], [0.25, 0.25, 0.025, 0.5])
        XCTAssertEqual(desktopCaptureDrag(40, 80, 20, 20, 0, 100, 0, &x, &y, &w, &h), 2)
        XCTAssertEqual([x, y, w, h], [0, 0.25, 0.5, 0.75])
    }
}
