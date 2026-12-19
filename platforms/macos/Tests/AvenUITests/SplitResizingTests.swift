import AvenKit
import XCTest
@testable import AvenUI

final class SplitResizingTests: XCTestCase {
    private let bounds = CGRect(x: 30, y: 50, width: 900, height: 600)

    private func split(_ layout: SplitLayout, sizing: SplitSizing? = nil) -> AvenSplit {
        let ids = (0..<layout.tileCount).map { _ in UUID() }
        return AvenSplit(tabIDs: ids, layout: layout, anchor: ids[0], sizing: sizing)
    }

    func testEveryLayoutExposesItsWholeGapsAndKeepsHandlesOffThePages() {
        for layout in SplitLayout.allCases {
            let panes = layout.frames(in: bounds)
            let dividers = layout.dividers(in: bounds)
            XCTAssertEqual(dividers.count, layout == .grid ? 4 : layout.tileCount - 1)
            for divider in dividers {
                XCTAssertTrue(bounds.contains(divider.frame))
                XCTAssertTrue(panes.allSatisfy { !$0.intersects(divider.frame) })
                XCTAssertGreaterThan(divider.frame.width, 0)
                XCTAssertGreaterThan(divider.frame.height, 0)
            }
            if layout == .sideBySide { XCTAssertEqual(dividers[0].frame.height, bounds.height) }
            if layout == .stacked { XCTAssertEqual(dividers[0].frame.width, bounds.width) }
        }
    }

    func testFourPanesBecomeRowsOrColumnsAndGroupedResizeMovesAllFour() throws {
        for verticalPair in [false, true] {
            var value = split(.grid)
            let id: SplitDivider.ID = verticalPair ? .left : .top
            let divider = try XCTUnwrap(value.layout.dividers(in: bounds).first { $0.id == id })
            var drag = SplitResizeSession(split: value, divider: divider)
            XCTAssertFalse(drag.update(translation: 90))
            value.sizing = drag.sizing
            XCTAssertEqual(value.sizing?.gridAxis, verticalPair ? .columns : .rows)
            let panes = value.layout.frames(in: bounds, sizing: value.sizing)
            if verticalPair {
                XCTAssertNotEqual(panes[0].height, panes[2].height)
                XCTAssertEqual(panes[1].height, panes[3].height)
            } else {
                XCTAssertNotEqual(panes[0].width, panes[1].width)
                XCTAssertEqual(panes[2].width, panes[3].width)
            }
            let handles = value.layout.dividers(in: bounds, sizing: value.sizing)
            XCTAssertEqual(handles.count, 3)
            let grouped = try XCTUnwrap(handles.first { $0.id == .primary })
            XCTAssertEqual(
                verticalPair ? grouped.frame.height : grouped.frame.width,
                verticalPair ? bounds.height : bounds.width)
            var groupDrag = SplitResizeSession(split: value, divider: grouped)
            _ = groupDrag.update(translation: 70)
            let resized = value.layout.frames(in: bounds, sizing: groupDrag.sizing)
            if verticalPair {
                XCTAssertEqual(resized[0].width, resized[2].width)
                XCTAssertEqual(resized[1].width, resized[3].width)
                XCTAssertNotEqual(resized[0].width, panes[0].width)
            } else {
                XCTAssertEqual(resized[0].height, resized[1].height)
                XCTAssertEqual(resized[2].height, resized[3].height)
                XCTAssertNotEqual(resized[0].height, panes[0].height)
            }
            var reset = SplitResizeSession(split: value, divider: divider)
            XCTAssertTrue(reset.update(translation: -90))
            XCTAssertEqual(reset.sizing.secondary, 0.5)
            XCTAssertNil(reset.sizing.normalized(for: .grid))
            XCTAssertEqual(value.layout.dividers(in: bounds, sizing: reset.sizing.normalized(for: .grid)).count, 4)
        }
    }

    func testMidpointSnapHasHysteresisAndOnlySignalsWhenEnteringIt() throws {
        let value = split(.sideBySide, sizing: SplitSizing(primary: 0.3))
        let divider = try XCTUnwrap(value.layout.dividers(in: bounds, sizing: value.sizing).first)
        var drag = SplitResizeSession(split: value, divider: divider)
        let center = divider.length * 0.2
        XCTAssertTrue(drag.update(translation: center))
        XCTAssertEqual(drag.sizing.primary, 0.5)
        XCTAssertFalse(drag.update(translation: center + 11))
        XCTAssertEqual(drag.sizing.primary, 0.5)
        XCTAssertFalse(drag.update(translation: center + 13))
        XCTAssertGreaterThan(drag.sizing.primary, 0.5)
        XCTAssertTrue(drag.update(translation: center + 7))
        XCTAssertEqual(drag.sizing.primary, 0.5)
        let previous = drag.sizing
        XCTAssertFalse(drag.update(translation: .nan))
        XCTAssertEqual(drag.sizing, previous)
    }

    func testMinimumPaneSizesAndThreeColumnNeighborsStayValid() throws {
        for layout in SplitLayout.allCases {
            let value = split(layout)
            for divider in layout.dividers(in: bounds) {
                for distance: CGFloat in [-10000, 10000] {
                    var drag = SplitResizeSession(split: value, divider: divider)
                    _ = drag.update(translation: distance)
                    let panes = layout.frames(in: bounds, sizing: drag.sizing)
                    XCTAssertTrue(drag.sizing.isValid(for: layout))
                    for pane in panes {
                        XCTAssertTrue(bounds.contains(pane), layout.title)
                        XCTAssertGreaterThanOrEqual(pane.width, 160 - 0.001)
                        XCTAssertGreaterThanOrEqual(pane.height, 120 - 0.001)
                    }
                }
            }
        }
        let value = split(.columns)
        let divider = value.layout.dividers(in: bounds)[0]
        var drag = SplitResizeSession(split: value, divider: divider)
        _ = drag.update(translation: 30)
        assertSplitFrame(
            value.layout.frames(in: bounds, sizing: drag.sizing)[2], equals: value.layout.frames(in: bounds)[2])
    }
}
