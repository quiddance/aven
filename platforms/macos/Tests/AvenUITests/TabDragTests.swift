import AvenKit
import XCTest
@testable import AvenUI

final class TabDragTests: XCTestCase {
    func testHapticsFollowDropPositionsWithoutRepeatingForMotionOrEquivalentRowEdges() async {
        await MainActor.run {
            let drag = TabDragSession(), tab = UUID(), space = UUID()
            let area = UUID(), otherArea = UUID(), row = UUID(), nextRow = UUID()
            let first = UUID(), second = UUID(), frame = CGRect(x: 0, y: 0, width: 200, height: 100)
            var bumps = 0
            drag.hapticFeedback = { bumps += 1 }
            let cue: (UUID, CGPoint) -> TabDragSession.DropCue? = { _, point in
                .insertion(space: space, placement: .tabs, before: point.y < 18 ? first : second, groupWith: nil)
            }
            drag.register(area, frame: frame, priority: 0) { _, _ in }
            drag.register(otherArea, frame: frame.offsetBy(dx: 220, dy: 0), priority: 0) { _, _ in }
            drag.register(row, frame: CGRect(x: 0, y: 0, width: 200, height: 37), priority: 2, cue: cue) { _, _ in }
            drag.register(
                nextRow, frame: CGRect(x: 0, y: 37, width: 200, height: 37), priority: 2,
                cue: { _, _ in
                    .insertion(space: space, placement: .tabs, before: second, groupWith: nil)
                }
            ) { _, _ in }
            XCTAssertEqual(bumps, 0)
            let start = CGPoint(x: 10, y: 10)
            @MainActor func move(_ point: CGPoint) {
                drag.update(tab, at: point, startingAt: start, sourceFrame: frame)
            }
            move(start)
            XCTAssertEqual(bumps, 1)
            move(CGPoint(x: 20, y: 12))
            drag.register(
                row, frame: CGRect(x: 1, y: 0, width: 199, height: 37), priority: 2,
                insertion: { _, _ in CGRect(x: 1, y: 0, width: 199, height: 2) }, cue: cue
            ) { _, _ in }
            XCTAssertEqual(bumps, 1, "Layout changes must not repeat the same drop cue")
            move(CGPoint(x: 20, y: 30))
            XCTAssertEqual(bumps, 2)
            move(CGPoint(x: 20, y: 40))
            XCTAssertEqual(drag.targetID, nextRow)
            XCTAssertEqual(bumps, 2, "After one row and before the next are the same insertion")
            move(CGPoint(x: 20, y: 90))
            XCTAssertEqual(bumps, 3)
            move(CGPoint(x: 240, y: 90))
            XCTAssertEqual(bumps, 4)
            move(CGPoint(x: 600, y: 90))
            XCTAssertEqual(bumps, 4)
            move(CGPoint(x: 20, y: 90))
            XCTAssertEqual(bumps, 5)
            drag.hapticFeedback = nil
            move(start)
            XCTAssertEqual(bumps, 5)
            XCTAssertEqual(drag.targetID, row)
            drag.cancel()
            XCTAssertEqual(bumps, 5)
        }
    }

    func testInvalidDropCueAndCancellationAreSilentAndANewDragCanBumpAgain() async {
        await MainActor.run {
            let drag = TabDragSession(), tab = UUID(), target = UUID(), space = UUID()
            let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
            var bumps = 0
            drag.hapticFeedback = { bumps += 1 }
            drag.register(
                target, frame: frame, priority: 0,
                cue: { _, point in
                    point.x < 20 ? nil : .insertion(space: space, placement: .essentials, before: nil, groupWith: nil)
                }
            ) { _, _ in }
            let start = CGPoint(x: 10, y: 10)
            drag.update(tab, at: start, startingAt: start, sourceFrame: frame)
            XCTAssertEqual(bumps, 0)
            drag.update(tab, at: CGPoint(x: 30, y: 10), startingAt: start, sourceFrame: frame)
            XCTAssertEqual(bumps, 1)
            drag.cancel()
            drag.finish()
            XCTAssertEqual(bumps, 1)
            drag.update(tab, at: CGPoint(x: 30, y: 10), startingAt: start, sourceFrame: frame)
            XCTAssertEqual(bumps, 2)
            drag.cancel()
        }
    }

    func testSpecificTargetWinsAndMoveWaitsUntilDragImageIsRemoved() async {
        let moved = expectation(description: "Tab moved")
        await MainActor.run {
            let drag = TabDragSession(), tab = UUID(), area = UUID(), row = UUID()
            let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
            drag.register(area, frame: frame, priority: 0) { _, _ in XCTFail("The area swallowed its row target") }
            drag.register(
                row, frame: CGRect(x: 0, y: 0, width: 200, height: 36), priority: 1, essentialWidth: 70,
                insertion: { _, _ in CGRect(x: 16, y: 36, width: 184, height: 2) }
            ) { [weak drag] received, point in
                XCTAssertEqual(received, tab)
                XCTAssertEqual(point, CGPoint(x: 30, y: 18))
                XCTAssertNil(drag?.tabID)
                XCTAssertNil(drag?.targetID)
                XCTAssertNil(drag?.essentialWidth)
                XCTAssertNil(drag?.insertionFrame)
                XCTAssertFalse(drag?.finishing ?? true)
                moved.fulfill()
            }
            drag.update(tab, at: CGPoint(x: 30, y: 18), startingAt: CGPoint(x: 20, y: 18), sourceFrame: frame)
            XCTAssertEqual(drag.targetID, row)
            XCTAssertEqual(drag.essentialWidth, 70)
            XCTAssertEqual(drag.insertionFrame, CGRect(x: 16, y: 36, width: 184, height: 2))
            drag.finish()
            XCTAssertTrue(drag.finishing)
            XCTAssertEqual(drag.tabID, tab)
            XCTAssertEqual(drag.targetID, row)
            XCTAssertEqual(drag.essentialWidth, 70)
            XCTAssertNotNil(drag.insertionFrame)
        }
        await fulfillment(of: [moved], timeout: 1)
    }

    func testPaneDragUsesThePlaceholderDimensionsAndDetachesOnlyOnSidebarDrop() async {
        let dropped = expectation(description: "Pane detached into sidebar")
        await MainActor.run {
            let drag = TabDragSession(), tab = UUID(), other = UUID(), web = UUID(), sidebar = UUID()
            let frame = CGRect(x: 300, y: 0, width: 800, height: 600)
            let sidebarFrame = CGRect(x: 0, y: 0, width: 300, height: 600)
            var detached: UUID?
            drag.detachSplit = { detached = $0 }
            drag.register(
                web, frame: frame, priority: 0,
                split: { id, point in
                    SplitGeometry.preview(moving: id, at: point, in: frame, ids: [tab, other], layout: .sideBySide)
                }
            ) { _, _ in XCTFail("The final drop belongs to the sidebar") }
            drag.register(sidebar, frame: sidebarFrame, priority: 0) { id, _ in
                XCTAssertEqual(id, tab)
                XCTAssertEqual(detached, tab)
                dropped.fulfill()
            }
            let start = CGPoint(x: 500, y: 20)
            drag.update(tab, at: CGPoint(x: 980, y: 240), startingAt: start, sourceFrame: frame, fromSplit: true)
            XCTAssertEqual(drag.splitPreview?.frame, SplitLayout.sideBySide.frames(in: frame).last)
            XCTAssertEqual(drag.splitPreview?.ids, [other, tab])
            XCTAssertNil(detached)
            drag.update(tab, at: CGPoint(x: 180, y: 240), startingAt: start, sourceFrame: frame, fromSplit: true)
            XCTAssertNil(drag.splitPreview)
            XCTAssertNil(detached)
            drag.finish()
        }
        await fulfillment(of: [dropped], timeout: 1)
    }

    func testFolderChildInsertionWinsOverASmallerOuterAppendStrip() async {
        await MainActor.run {
            let drag = TabDragSession(), tab = UUID(), strip = UUID(), child = UUID()
            let frame = CGRect(x: 16, y: 100, width: 284, height: 52)
            drag.register(strip, frame: CGRect(x: 0, y: 140, width: 300, height: 12), priority: 1) { _, _ in }
            drag.register(
                child, frame: frame, priority: 2,
                insertion: { _, point in
                    CGRect(x: 16, y: point.y < 118 ? 100 : 137, width: 284, height: 2)
                }
            ) { _, _ in }
            let start = CGPoint(x: 80, y: 110)
            drag.update(tab, at: start, startingAt: start, sourceFrame: frame)
            XCTAssertEqual(drag.insertionFrame?.minY, 100)
            drag.update(tab, at: CGPoint(x: 80, y: 146), startingAt: start, sourceFrame: frame)
            XCTAssertEqual(drag.targetID, child)
            XCTAssertEqual(drag.insertionFrame?.minY, 137)
            drag.cancel()
            XCTAssertNil(drag.insertionFrame)
        }
    }

    func testCancelOutsideAndRemovedTargetsCannotMoveTabs() async {
        await MainActor.run {
            let drag = TabDragSession(), target = UUID(), tab = UUID()
            let frame = CGRect(x: 0, y: 0, width: 200, height: 100), start = CGPoint(x: 20, y: 18)
            drag.register(target, frame: frame, priority: 0) { _, _ in XCTFail("Rejected drop moved a tab") }
            drag.update(tab, at: CGPoint(x: 300, y: 18), startingAt: start, sourceFrame: frame)
            XCTAssertNil(drag.targetID)
            drag.finish()
            drag.update(tab, at: CGPoint(x: 30, y: 18), startingAt: start, sourceFrame: frame)
            XCTAssertEqual(drag.targetID, target)
            drag.cancel()
            drag.update(tab, at: CGPoint(x: 30, y: 18), startingAt: start, sourceFrame: frame)
            XCTAssertNil(drag.tabID)
            drag.finish()
            drag.update(tab, at: CGPoint(x: 30, y: 18), startingAt: start, sourceFrame: frame)
            drag.remove(target)
            XCTAssertNil(drag.targetID)
            drag.finish()
        }
    }

    func testDragPreservesTheGrabPointThroughMovementReflowAndEssentialsMorph() async {
        await MainActor.run {
            for frame in [
                CGRect(x: 16, y: 400, width: 300, height: 37),
                CGRect(x: 1100, y: 200, width: 300, height: 37),
                CGRect(x: 620, y: -12, width: 232, height: 44),
            ] {
                let drag = TabDragSession(), tab = UUID(), target = UUID()
                let grab = CGPoint(x: 177, y: 23)
                let start = CGPoint(x: frame.minX + grab.x, y: frame.minY + grab.y)
                drag.update(tab, at: start, startingAt: start, sourceFrame: frame)
                XCTAssertEqual(drag.imageOrigin, frame.origin)
                let moved = CGPoint(x: start.x + 61, y: start.y - 95)
                let reflowed = frame.offsetBy(dx: -30, dy: -40)
                drag.update(tab, at: moved, startingAt: start, sourceFrame: reflowed)
                XCTAssertEqual(drag.grabOffset, grab)
                XCTAssertEqual(drag.sourceWidth, frame.width)
                XCTAssertEqual(drag.imageOrigin, CGPoint(x: frame.minX + 61, y: frame.minY - 95))
                let origin = drag.imageOrigin
                drag.register(
                    target, frame: CGRect(x: moved.x - 5, y: moved.y - 5, width: 100, height: 100), priority: 0,
                    essentialWidth: 70
                ) { _, _ in }
                XCTAssertEqual(drag.essentialWidth, 70)
                XCTAssertEqual(drag.imageOrigin, origin)
                drag.remove(target)
                XCTAssertNil(drag.essentialWidth)
                XCTAssertEqual(drag.imageOrigin, origin)
                drag.finish()
            }
        }
    }
}
