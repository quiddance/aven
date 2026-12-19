import AvenKit
import XCTest
@testable import AvenUI

// Reordering and resizing can compute the same divider through different fractions.
func assertSplitFrame(_ actual: CGRect, equals expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
    let accuracy: CGFloat = 1e-9
    XCTAssertEqual(actual.origin.x, expected.origin.x, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(actual.origin.y, expected.origin.y, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(actual.size.width, expected.size.width, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(actual.size.height, expected.size.height, accuracy: accuracy, file: file, line: line)
}

final class SplitGeometryTests: XCTestCase {
    private let bounds = CGRect(x: 300, y: 30, width: 900, height: 600)

    func testEveryLayoutHasNonoverlappingTilesInsideTheWebArea() {
        for layout in SplitLayout.allCases {
            let frames = layout.frames(in: bounds)
            XCTAssertEqual(frames.count, layout.tileCount)
            for (index, frame) in frames.enumerated() {
                XCTAssertTrue(bounds.contains(frame), layout.title)
                XCTAssertTrue(frames.dropFirst(index + 1).allSatisfy { !$0.intersects(frame) }, layout.title)
            }
        }
    }

    func testTwoPanesUseTheWholeTopAndBottomRowsAndTheMiddleSideSectors() throws {
        let ids = [UUID(), UUID()]
        let zones: [(layout: SplitLayout, slot: Int)] = [
            (.stacked, 0), (.stacked, 0), (.stacked, 0),
            (.sideBySide, 0), (.sideBySide, 0), (.sideBySide, 1),
            (.stacked, 1), (.stacked, 1), (.stacked, 1),
        ]
        for (index, zone) in zones.enumerated() {
            let center = sector(index)
            let point = index == 4 ? CGPoint(x: center.x - 10, y: center.y - 10) : center
            for startingLayout in [SplitLayout.sideBySide, .stacked] {
                let plan = try XCTUnwrap(
                    SplitGeometry.preview(moving: ids[1], at: point, in: bounds, ids: ids, layout: startingLayout))
                let expected = index == 4 ? startingLayout : zone.layout
                XCTAssertEqual(plan.layout, expected)
                XCTAssertEqual(plan.ids[zone.slot], ids[1])
                XCTAssertEqual(plan.frame, expected.frames(in: bounds)[zone.slot])
            }
            let added = try XCTUnwrap(
                SplitGeometry.preview(moving: ids[1], at: point, in: bounds, ids: [ids[0]], layout: nil))
            XCTAssertEqual(added.layout, zone.layout)
            XCTAssertEqual(added.ids[zone.slot], ids[1])
        }
    }

    func testThreePaneSectorsWorkFromEveryStartingLayout() throws {
        let ids = [UUID(), UUID(), UUID()]
        let zones: [(layout: SplitLayout, slot: Int)] = [
            (.columns, 0), (.topRow, 0), (.columns, 2),
            (.leadingColumn, 0), (.columns, 1), (.trailingColumn, 2),
            (.columns, 0), (.bottomRow, 2), (.columns, 2),
        ]
        for layout in SplitLayout.allCases where layout.tileCount == 3 {
            for (index, zone) in zones.enumerated() {
                for (source, moving) in ids.enumerated() {
                    let plan = try XCTUnwrap(
                        SplitGeometry.preview(moving: moving, at: sector(index), in: bounds, ids: ids, layout: layout))
                    var order = ids
                    if layout == zone.layout {
                        order.swapAt(source, zone.slot)
                    } else {
                        order.remove(at: source)
                        order.insert(moving, at: zone.slot)
                    }
                    XCTAssertEqual(plan.layout, zone.layout)
                    XCTAssertEqual(plan.ids, order)
                    assertSplitFrame(plan.frame, equals: zone.layout.frames(in: bounds)[zone.slot])
                }
            }
        }

        for (index, zone) in zones.enumerated() {
            let added = try XCTUnwrap(
                SplitGeometry.preview(
                    moving: ids[2], at: sector(index), in: bounds, ids: Array(ids.prefix(2)), layout: .stacked))
            XCTAssertEqual(added.layout, zone.layout)
            XCTAssertEqual(added.ids[zone.slot], ids[2])
            XCTAssertEqual(Set(added.ids), Set(ids))
        }
    }

    func testFourPanesKeepTheGridAndCanBeReorderedAtCapacity() throws {
        let ids = [UUID(), UUID(), UUID(), UUID()]
        let plan = try XCTUnwrap(
            SplitGeometry.preview(
                moving: ids[3], at: sector(8), in: bounds, ids: Array(ids.prefix(3)), layout: .topRow))
        XCTAssertEqual(plan.layout, .grid)
        XCTAssertEqual(plan.ids.last, ids[3])
        XCTAssertNil(SplitGeometry.preview(moving: UUID(), at: sector(8), in: bounds, ids: plan.ids, layout: .grid))
        let swap = try XCTUnwrap(
            SplitGeometry.preview(moving: ids[3], at: sector(0), in: bounds, ids: plan.ids, layout: .grid))
        XCTAssertEqual(swap.ids.first, ids[3])
        XCTAssertEqual(swap.ids.last, plan.ids.first)
    }

    private func sector(_ index: Int) -> CGPoint {
        CGPoint(
            x: bounds.minX + bounds.width * (CGFloat(index % 3) + 0.5) / 3,
            y: bounds.minY + bounds.height * (CGFloat(index / 3) + 0.5) / 3)
    }

    func testDropPreviewKeepsSizingForReorderAndResetsItForANewTopology() throws {
        let ids = [UUID(), UUID(), UUID()]
        let sizing = SplitSizing(primary: 0.2, secondary: 0.7)
        let reorder = try XCTUnwrap(
            SplitGeometry.preview(
                moving: ids[0], at: sector(4), in: bounds,
                ids: ids, layout: .columns, sizing: sizing))
        XCTAssertEqual(reorder.sizing, sizing)
        XCTAssertEqual(reorder.frame, SplitLayout.columns.frames(in: bounds, sizing: sizing)[1])
        let moved = try XCTUnwrap(
            SplitGeometry.preview(
                moving: ids[0], at: sector(1), in: bounds,
                ids: ids, layout: .columns, sizing: sizing))
        XCTAssertEqual(moved.layout, .topRow)
        XCTAssertNil(moved.sizing)
        XCTAssertEqual(moved.frame, SplitLayout.topRow.frames(in: bounds)[0])
        let added = try XCTUnwrap(
            SplitGeometry.preview(
                moving: UUID(), at: sector(8), in: bounds,
                ids: ids, layout: .columns, sizing: sizing))
        XCTAssertEqual(added.layout, .grid)
        XCTAssertNil(added.sizing)
    }
}
