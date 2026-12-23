import AvenCoreDesktopBridge
import Foundation
import XCTest

final class DesktopSidebarSelectionTests: XCTestCase {
    private let space = UUID().uuidString
    private let first = UUID().uuidString.lowercased()
    private let hidden = UUID().uuidString
    private let middle = UUID().uuidString
    private let last = UUID().uuidString

    private func select(
        clicked: String, modifiers: Int32, selected: String = "", order: String? = nil
    ) -> String? {
        let rows = order ?? "\(first),-\(hidden),\(middle),\(last)"
        guard let value = desktopSidebarSelection(space, first.uppercased(), clicked, rows, selected, modifiers)
        else { return nil }
        defer { disposeString(value) }
        return String(validatingCString: value)
    }

    func testToggleSeedsActiveAndRangesSkipHiddenButRetainOnUnion() {
        XCTAssertEqual(select(clicked: first, modifiers: 1), "")
        XCTAssertEqual(select(clicked: last, modifiers: 1), "\(first),\(last)")
        XCTAssertEqual(select(clicked: last, modifiers: 1, selected: last), "")
        XCTAssertEqual(select(clicked: last, modifiers: 2, selected: hidden), "\(first),\(middle),\(last)")
        XCTAssertEqual(select(clicked: middle, modifiers: 3, selected: hidden), "\(first),\(hidden),\(middle)")
        let stale = UUID().uuidString
        XCTAssertEqual(select(clicked: "", modifiers: 0, selected: "\(last),\(hidden),\(stale)"), "\(hidden),\(last)")
        XCTAssertEqual(select(clicked: "", modifiers: 0, selected: middle, order: ""), "")
    }

    func testMalformedOrInvisibleInputCannotExtendSelection() {
        XCTAssertNil(select(clicked: hidden, modifiers: 1))
        XCTAssertNil(select(clicked: UUID().uuidString, modifiers: 2))
        XCTAssertNil(select(clicked: last, modifiers: 4))
        XCTAssertNil(select(clicked: last, modifiers: 0))
        XCTAssertNil(select(clicked: "", modifiers: 1))
        XCTAssertNil(select(clicked: last, modifiers: 1, selected: "-\(hidden)"))
        XCTAssertNil(select(clicked: last, modifiers: 1, selected: "\(first),\(first.uppercased())"))
        XCTAssertNil(select(clicked: last, modifiers: 1, order: "\(last),"))
        XCTAssertNil(select(clicked: last, modifiers: 1, order: "\(last),-\(last)"))
        XCTAssertNil(desktopSidebarSelection(nil, first, last, "\(first),\(last)", "", 1))
    }
}
