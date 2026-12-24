import AvenCore
import Foundation
import XCTest

final class CaptureTests: XCTestCase {
    func testCaptureRequiresTheCurrentPaneAndANewGenerationForRetakes() throws {
        let tab = UUID()
        let profile = UUID()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        typealias Request = CaptureRequest<Int>
        func source(
            tabID: UUID? = nil, page: Int = 5, profileID: UUID? = nil, address: URL? = nil,
            developer: Bool = true, library: Bool = false, reader: Bool = false
        ) -> Request.Source? {
            Request.Source(
                tab: tabID ?? tab, page: page, profile: profileID ?? profile, url: address ?? url,
                developerMode: developer, library: library, reader: reader)
        }
        let initial = try XCTUnwrap(source())
        let request = Request(initial)
        XCTAssertTrue(request.matches(source()))
        XCTAssertNotEqual(request, Request(initial))
        XCTAssertFalse(request.matches(nil))
        XCTAssertFalse(request.matches(source(tabID: UUID())))
        XCTAssertFalse(request.matches(source(page: 6)))
        XCTAssertFalse(request.matches(source(profileID: UUID())))
        XCTAssertFalse(request.matches(source(address: url.appendingPathComponent("next"))))
        XCTAssertNil(source(developer: false))
        XCTAssertNil(source(library: true))
        XCTAssertNil(source(reader: true))
    }

    func testClampsFinitePointerCoordinatesAndRejectsInvalidViewports() {
        let size = CGSize(width: 100, height: 200)
        XCTAssertEqual(CaptureGeometry.normalized(CGPoint(x: -8, y: 400), in: size), CGPoint(x: 0, y: 1))
        XCTAssertEqual(CaptureGeometry.normalized(CGPoint(x: 60, y: 80), in: size), CGPoint(x: 0.6, y: 0.4))
        for invalid in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertNil(CaptureGeometry.normalized(CGPoint(x: invalid, y: 42), in: size))
            XCTAssertNil(CaptureGeometry.gesture(from: .zero, to: CGPoint(x: 5, y: invalid), in: size, dragging: true))
            XCTAssertFalse(CaptureGeometry.isUnitPoint(CGPoint(x: invalid, y: 0)))
            XCTAssertFalse(CaptureGeometry.isUnitRect(CGRect(x: 0, y: 0, width: 1, height: invalid)))
        }
        for invalid in [CGFloat.nan, .infinity, -.infinity, 0, -1] {
            XCTAssertNil(CaptureGeometry.normalized(.zero, in: CGSize(width: invalid, height: 50)))
            XCTAssertNil(
                CaptureGeometry.gesture(from: .zero, to: .zero, in: CGSize(width: 50, height: invalid), dragging: false)
            )
        }
    }

    func testDragThresholdUsesDistanceAndStaysLatchedAfterReversing() {
        let size = CGSize(width: 100, height: 100)
        func gesture(_ x: CGFloat, _ y: CGFloat, dragging: Bool = false) -> CaptureGeometry.Gesture? {
            CaptureGeometry.gesture(from: .zero, to: CGPoint(x: x, y: y), in: size, dragging: dragging)
        }
        XCTAssertEqual(gesture(2, 2), .click(CGPoint(x: 0.02, y: 0.02)))
        XCTAssertEqual(gesture(3, 3), .drag(CGRect(x: 0, y: 0, width: 0.03, height: 0.03), canCapture: true))
        XCTAssertEqual(gesture(4, 0), .drag(CGRect(x: 0, y: 0, width: 0.04, height: 0), canCapture: false))
        XCTAssertEqual(gesture(0, 0, dragging: true), .drag(.zero, canCapture: false))
        XCTAssertEqual(
            gesture(2, 2, dragging: true), .drag(CGRect(x: 0, y: 0, width: 0.02, height: 0.02), canCapture: true))
    }

    func testReversedDragMeasuresClippedDimensionsBeforeNormalizing() {
        let size = CGSize(width: 100, height: 100)
        func drag(to end: CGPoint) -> CaptureGeometry.Gesture? {
            CaptureGeometry.gesture(from: CGPoint(x: 13, y: 105), to: end, in: size, dragging: false)
        }
        XCTAssertEqual(
            drag(to: CGPoint(x: 11, y: 98)),
            .drag(CGRect(x: 0.11, y: 0.98, width: 0.02, height: 0.02), canCapture: true))
        XCTAssertEqual(
            drag(to: CGPoint(x: -9, y: 99)), .drag(CGRect(x: 0, y: 0.99, width: 0.13, height: 0.01), canCapture: false))
    }
}
