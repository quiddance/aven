import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopGeckoBookmarkImportTests: XCTestCase {
    func testZenBookmarksKeepSourceOrderAndOnlySupportedRoots() throws {
        var status: Int32 = 0
        let handle = desktopGeckoBookmarkImport(
            nil,
            { _, sql, rows, append in
                XCTAssertTrue(String(cString: sql).contains("ORDER BY b.parent, b.position, b.id LIMIT 20001"))
                XCTAssertEqual(append(rows, 1, 0, "toolbar_____", "Toolbar", nil), 1)
                XCTAssertEqual(append(rows, 2, 0, "tags________", "Tags", nil), 1)
                XCTAssertEqual(append(rows, 3, 1, nil, "Folder", nil), 1)
                XCTAssertEqual(append(rows, 4, 1, nil, "Second", "https://second.test/"), 1)
                XCTAssertEqual(append(rows, 5, 1, nil, "Also in Toolbar", "https://first.test/"), 1)
                XCTAssertEqual(append(rows, 6, 2, nil, "Not a bookmark", "https://tag.test/"), 1)
                XCTAssertEqual(append(rows, 7, 3, nil, "First", "https://first.test/"), 1)
                XCTAssertEqual(append(rows, 8, 3, nil, "Unsafe", "file:///removed"), 1)
                return 1
            }, &status)
        defer { closeDesktopBookmarks(handle) }
        XCTAssertEqual(status, 1)
        let draft = try XCTUnwrap(handle)
        let bookmarks = Unmanaged<DesktopBookmarkImport>.fromOpaque(draft).takeUnretainedValue().bookmarks
        var space = AvenSpace(name: "Zen", profileID: UUID())
        let report = bookmarks.addPins(to: &space)
        XCTAssertEqual([report.pins, report.duplicates, report.skipped], [3, 0, 1])
        XCTAssertEqual(space.tabs.map(\.title), ["First", "Second", "Also in Toolbar"])
        XCTAssertEqual(space.folders.map(\.name), ["Toolbar", "Folder"])
    }

    func testCancellationAndInvalidRowsDiscardTheWholeSource() {
        var status: Int32 = 0
        let canceled = desktopGeckoBookmarkImport(
            nil,
            { _, _, rows, append in
                XCTAssertEqual(append(rows, 1, 0, "menu________", "Menu", nil), 1)
                XCTAssertEqual(append(rows, 2, 1, nil, "Link", "https://test.example/"), 1)
                return -3
            }, &status)
        XCTAssertNil(canceled)
        XCTAssertEqual(status, -3)
        let invalid = desktopGeckoBookmarkImport(
            nil,
            { _, _, rows, append in
                XCTAssertEqual(append(rows, 1, 0, "toolbar_____", "Toolbar", nil), 1)
                XCTAssertEqual(append(rows, 2, 1, nil, "Link", "https://test.example/"), 1)
                XCTAssertEqual(append(rows, 2, 1, nil, "Conflicting ID", "https://other.example/"), -1)
                return 1
            }, &status)
        XCTAssertNil(invalid)
        XCTAssertEqual(status, -1)
        XCTAssertNil(desktopGeckoBookmarkImport(nil, { _, _, _, _ in 1 }, &status))
        XCTAssertEqual(status, -1)
    }

    func testOversizedAndNulFieldsAreRejected() {
        var status: Int32 = 0
        XCTAssertNil(
            desktopGeckoBookmarkImport(
                nil,
                { _, _, rows, append in
                    append(rows, 1, 0, "toolbar_____", String(repeating: "a", count: 32_769), nil)
                }, &status))
        XCTAssertEqual(status, -2)
        var reader = GeckoBookmarkReader()
        XCTAssertThrowsError(try reader.append(id: 1, parent: 0, guid: "menu________\0suffix", title: "", url: nil))
    }
}
