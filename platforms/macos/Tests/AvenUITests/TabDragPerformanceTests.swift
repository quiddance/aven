import Combine
import XCTest
@testable import AvenUI

@MainActor
final class TabDragPerformanceTests: XCTestCase {
    func testScrollingKeepsIncomingTargetsCurrentWithoutResolvingIdleRows() {
        let drag = TabDragSession(), tab = UUID(), before = UUID(), target = UUID(), space = UUID()
        var resolutions = 0
        func register(y: CGFloat) {
            let frame = CGRect(x: 0, y: y, width: 300, height: 37)
            drag.register(
                target, frame: frame, priority: 2, insertion: { _, _ in frame },
                cue: { _, _ in
                    resolutions += 1
                    return .insertion(space: space, placement: .tabs, before: before, groupWith: nil)
                }
            ) { _, _ in }
        }
        for y in 0...200 { register(y: CGFloat(y)) }
        XCTAssertEqual(resolutions, 0)
        XCTAssertNil(drag.incomingTab(tab, at: CGPoint(x: 10, y: 10)))
        XCTAssertEqual(drag.incomingTab(tab, at: CGPoint(x: 10, y: 210)), before)
        XCTAssertEqual(resolutions, 1)
        // Unrelated scrolling rows must not clear another window's active insertion line.
        let other = UUID()
        drag.register(other, frame: .zero, priority: 0) { _, _ in }
        drag.remove(other)
        XCTAssertEqual(drag.insertionFrame?.minY, 200)
        _ = drag.incomingTab(tab, at: nil)
        XCTAssertNil(drag.insertionFrame)
    }

    func testPointerMovementDoesNotInvalidateTheBrowserAndEverySidebarRow() {
        let drag = TabDragSession(), tab = UUID(), target = UUID()
        let frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        drag.register(target, frame: frame, priority: 0) { _, _ in }
        drag.update(tab, at: CGPoint(x: 20, y: 20), startingAt: .zero, sourceFrame: frame)
        var changes = 0
        let observer = drag.objectWillChange.sink { changes += 1 }
        var pointerChanges = 0
        let pointerObserver = drag.pointer.$location.dropFirst().sink { _ in pointerChanges += 1 }
        let start = ProcessInfo.processInfo.systemUptime
        for index in 1...1000 {
            let point = CGPoint(x: 20 + Double(index % 100), y: 20)
            drag.update(tab, at: point, startingAt: .zero, sourceFrame: frame)
            drag.update(tab, at: point, startingAt: .zero, sourceFrame: frame)
        }
        print(
            "AVEN_DRAG_MEASURE pointer_updates=2000 browser_invalidations=\(changes) ms=\((ProcessInfo.processInfo.systemUptime-start)*1000)"
        )
        withExtendedLifetime(observer) { XCTAssertEqual(changes, 0) }
        withExtendedLifetime(pointerObserver) { XCTAssertEqual(pointerChanges, 1000) }
        drag.cancel()
    }

    func testMovingWithinTheSameIncomingSlotDoesNotClearAndRepublishItsLine() {
        let drag = TabDragSession(), tab = UUID(), before = UUID(), target = UUID(), space = UUID()
        drag.register(
            target, frame: CGRect(x: 0, y: 0, width: 300, height: 37), priority: 2,
            insertion: { _, _ in CGRect(x: 0, y: 0, width: 300, height: 2) },
            cue: { _, _ in .insertion(space: space, placement: .tabs, before: before, groupWith: nil) }
        ) { _, _ in }
        _ = drag.incomingTab(tab, at: CGPoint(x: 10, y: 10))
        var changes = 0
        let observer = drag.objectWillChange.sink { changes += 1 }
        for x in 1...1000 {
            XCTAssertEqual(drag.incomingTab(tab, at: CGPoint(x: 10 + x % 200, y: 10)), before)
        }
        print("AVEN_DRAG_MEASURE incoming_updates=1000 browser_invalidations=\(changes)")
        withExtendedLifetime(observer) { XCTAssertEqual(changes, 0) }
    }
}
