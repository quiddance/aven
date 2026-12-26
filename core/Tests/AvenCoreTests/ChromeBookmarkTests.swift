import Foundation
import XCTest

@testable import AvenCore

final class ChromeBookmarkTests: XCTestCase {
    private func tree(_ names: [String]) -> Data {
        let links = names.map { name in
            #"{"type":"url","name":"\#(name)","url":"https://\#(name).example/"}"#
        }.joined(separator: ",")
        return Data(#"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[\#(links)]}}}"#.utf8)
    }

    func testBothStoresUseOnePlanForFoldersAndDuplicates() throws {
        let result = ChromeBookmarks { self.tree($0 == .local ? ["local", "both"] : ["both", "account"]) }
        let plan = try XCTUnwrap(result.bookmarks)
        var space = AvenSpace(name: "Test", profileID: UUID())
        let preview = plan.preview(in: space)
        XCTAssertEqual(preview.pins, 3)
        XCTAssertEqual(preview.duplicates, 1)
        XCTAssertEqual(preview.folders, 1)
        XCTAssertEqual(plan.addPins(to: &space), preview)
        XCTAssertEqual(space.tabs.map(\.title), ["local", "both", "account"])
        XCTAssertTrue(result.failures.isEmpty)
    }

    func testMissingAndEmptyAreDistinctFromMalformedOrUnsupported() throws {
        for store in ChromeBookmarkStore.allCases {
            for other in [nil, tree([])] {
                let result = ChromeBookmarks { $0 == store ? self.tree(["ok"]) : other }
                XCTAssertTrue(result.hasPins)
                XCTAssertTrue(result.failures.isEmpty)
            }
            for bad in [
                Data(), Data(#"{"roots":{"unsupported":{}}}"#.utf8),
                Data(repeating: 0, count: BookmarkImport.maximumFileSize + 1),
            ] {
                let result = ChromeBookmarks { $0 == store ? bad : self.tree(["ok"]) }
                XCTAssertTrue(result.hasPins)
                XCTAssertEqual(result.failures, [store])
            }
        }
        let empty = ChromeBookmarks { _ in self.tree([]) }
        XCTAssertFalse(empty.hasPins)
        XCTAssertEqual(empty.emptyRow?.failed, false)
    }

    func testSolitaryAccountFileIsEvidenceOnlyForChromeWithRecognizedStructure() {
        func profile(_ chrome: Bool, _ data: Data) -> Bool {
            BrowserFolderLayout.chromiumProfile(
                chrome: chrome, file: { $0 == "AccountBookmarks" }, history: { false }, json: { _ in data })
        }
        XCTAssertTrue(profile(true, tree(["one"])))
        XCTAssertFalse(profile(false, tree(["one"])))
        XCTAssertFalse(profile(true, Data("{}".utf8)))
    }
}
