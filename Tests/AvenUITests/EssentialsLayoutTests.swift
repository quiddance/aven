import AvenKit
import XCTest
@testable import AvenUI

final class EssentialsLayoutTests: XCTestCase {
    func testShortRowsSpreadAndLargerGridsStayFourColumnsByThreeRows() {
        for count in 1...AvenSpace.essentialsLimit {
            let layout = EssentialsLayout(ids: (0..<count).map { _ in UUID() }, width: 304)
            XCTAssertEqual(layout.columns, min(4, count))
            XCTAssertEqual(layout.tileWidth * CGFloat(layout.columns) + CGFloat(layout.columns - 1) * 8, 304, accuracy: 0.001)
            XCTAssertLessThanOrEqual(layout.rows, 3)
            let last = layout.position(count - 1)
            XCTAssertLessThanOrEqual(last.x + layout.tileWidth, 304.001)
            XCTAssertEqual(last.y + 52, layout.height)
        }
    }

    func testNewPlaceholderSqueezesExistingItemsThenOpensANewRow() throws {
        let incoming = UUID()
        for count in [1, 2, 3, 4, 8, 11] {
            let ids = (0..<count).map { _ in UUID() }
            let original = EssentialsLayout(ids: ids, width: 304)
            let preview = try XCTUnwrap(original.preview(incoming, at: .zero))
            XCTAssertEqual(preview.ids, ids + [incoming])
            if count < 4 { XCTAssertLessThan(preview.tileWidth, original.tileWidth) }
            if count == 4 || count == 8 {
                XCTAssertEqual(preview.height, original.height + 60)
                XCTAssertEqual(preview.position(count).x, 0)
            }
        }
    }

    func testFullGridCanReorderButCannotPreviewAThirteenthItem() throws {
        let ids = (0..<12).map { _ in UUID() }
        let grid = EssentialsLayout(ids: ids, width: 304)
        XCTAssertNil(grid.preview(UUID(), at: .zero))
        let reordered = try XCTUnwrap(grid.preview(ids[0], at: CGPoint(x: 300, y: 70)))
        XCTAssertEqual(reordered.ids.count, 12)
        XCTAssertEqual(Set(reordered.ids), Set(ids))
        XCTAssertEqual(reordered.ids[7], ids[0])
        XCTAssertEqual(reordered.next(after: ids[0]), ids[8])
    }
}
