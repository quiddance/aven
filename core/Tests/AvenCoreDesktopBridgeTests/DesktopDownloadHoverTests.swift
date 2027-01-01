@testable import AvenCoreDesktopBridge
import XCTest

final class DesktopDownloadHoverTests: XCTestCase {
    func testOnlyButtonCanRevealAndCancelledTimersDoNotShortenDwell() throws {
        var hover = DesktopDownloadHover()
        let idle = hover.send(.popup(true))
        XCTAssertFalse(idle.isPresented)
        XCTAssertNil(idle.pending)
        XCTAssertEqual(hover.send(.timer(0)), idle)
        let waiting = hover.send(.button(true))
        let first = try XCTUnwrap(waiting.pending)
        XCTAssertFalse(waiting.isPresented)
        XCTAssertEqual(first.delayMilliseconds, 240)
        XCTAssertEqual(hover.send(.button(true)), waiting)
        XCTAssertEqual(hover.send(.button(false)), idle)
        let next = hover.send(.button(true))
        let second = try XCTUnwrap(next.pending)
        XCTAssertNotEqual(second.token, first.token)
        XCTAssertEqual(hover.send(.timer(first.token)), next)
        let visible = hover.send(.timer(second.token))
        XCTAssertTrue(visible.isPresented)
        XCTAssertEqual(visible.animationMilliseconds, 180)
        XCTAssertNil(visible.pending)
        let repeated = hover.send(.timer(second.token))
        XCTAssertTrue(repeated.isPresented)
        XCTAssertEqual(repeated.animationMilliseconds, 0)
        XCTAssertNil(repeated.pending)
    }

    func testCrossingGapAndOverlappingSurfacesInBothDirections() throws {
        var hover = DesktopDownloadHover()
        let show = try XCTUnwrap(hover.send(.button(true)).pending)
        hover.send(.timer(show.token))
        let first = try XCTUnwrap(hover.send(.button(false)).pending)
        XCTAssertEqual(first.delayMilliseconds, 180)
        let held = hover.send(.popup(true))
        XCTAssertTrue(held.isPresented)
        XCTAssertNil(held.pending)
        XCTAssertEqual(hover.send(.timer(first.token)), held)
        XCTAssertEqual(hover.send(.button(true)), held)
        XCTAssertEqual(hover.send(.popup(false)), held)
        XCTAssertEqual(hover.send(.popup(true)), held)
        XCTAssertEqual(hover.send(.button(false)), held)
        let second = try XCTUnwrap(hover.send(.popup(false)).pending)
        XCTAssertEqual(hover.send(.button(true)), held)
        let waiting = hover.send(.button(false))
        XCTAssertTrue(waiting.isPresented)
        XCTAssertEqual(hover.send(.timer(second.token)), waiting)
        XCTAssertEqual(hover.send(.button(false)), waiting)
        let hide = try XCTUnwrap(waiting.pending)
        let closed = hover.send(.timer(hide.token))
        XCTAssertFalse(closed.isPresented)
        XCTAssertEqual(closed.animationMilliseconds, 180)
        XCTAssertNil(closed.pending)
    }

    func testResetAndDismissInvalidateCallbacksAcrossReopening() throws {
        var hover = DesktopDownloadHover()
        for event in [DesktopDownloadHover.Event.reset, .dismiss] {
            let cancelled = try XCTUnwrap(hover.send(.button(true)).pending)
            let idle = hover.send(event)
            XCTAssertFalse(idle.isPresented)
            XCTAssertNil(idle.pending)
            XCTAssertEqual(hover.send(.timer(cancelled.token)), idle)
            let next = hover.send(.button(true))
            XCTAssertEqual(hover.send(.timer(cancelled.token)), next)
            let show = try XCTUnwrap(next.pending)
            hover.send(.timer(show.token))
            hover.send(.popup(true))
            let closed = hover.send(event)
            XCTAssertFalse(closed.isPresented)
            XCTAssertNil(closed.pending)
            if case .reset = event {
                XCTAssertEqual(closed.animationMilliseconds, 0)
            } else {
                XCTAssertEqual(closed.animationMilliseconds, 180)
            }
            XCTAssertEqual(hover.send(.popup(true)), idle)
            let reopen = try XCTUnwrap(hover.send(.button(true)).pending)
            hover.send(.timer(reopen.token))
            let hide = try XCTUnwrap(hover.send(.button(false)).pending)
            hover.send(event)
            XCTAssertEqual(hover.send(.timer(hide.token)), idle)
        }
    }

    func testWindowsDragDefersOnlyTimedCloseAndReducedMotionPreservesDelays() throws {
        var hover = DesktopDownloadHover()
        let show = try XCTUnwrap(hover.send(.button(true), reduceMotion: true).pending)
        XCTAssertEqual(show.delayMilliseconds, 240)
        let visible = hover.send(.timer(show.token), reduceMotion: true, dragActive: true)
        XCTAssertTrue(visible.isPresented)
        XCTAssertEqual(visible.animationMilliseconds, 0)
        var hide = try XCTUnwrap(hover.send(.button(false), reduceMotion: true).pending)
        XCTAssertEqual(hide.delayMilliseconds, 180)
        for _ in 0..<2 {
            let deferred = hover.send(.timer(hide.token), dragActive: true)
            XCTAssertTrue(deferred.isPresented)
            XCTAssertEqual(deferred.animationMilliseconds, 0)
            XCTAssertEqual(hover.send(.timer(hide.token)), deferred)
            hide = try XCTUnwrap(deferred.pending)
            XCTAssertEqual(hide.delayMilliseconds, 180)
        }
        let closed = hover.send(.timer(hide.token), reduceMotion: true)
        XCTAssertFalse(closed.isPresented)
        XCTAssertEqual(closed.animationMilliseconds, 0)
        XCTAssertNil(closed.pending)
    }
}
