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

    func testPlacementUsesTheEntireFolderPathAndKeepsTheFirstCopy() throws {
        let local = Data(
            #"""
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"folder","name":"Work","children":[
                {"type":"folder","name":"Links","children":[
                  {"type":"url","name":"Local","url":"https://EXAMPLE.test:443"}]}]},
              {"type":"folder","name":"Empty","children":[]}]}}}
            """#.utf8)
        let account = Data(
            #"""
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"folder","name":"Work","children":[
                {"type":"folder","name":"Links","children":[
                  {"type":"url","name":"Account","url":"https://example.test/"}]}]},
              {"type":"folder","name":"Home","children":[
                {"type":"folder","name":"Links","children":[
                  {"type":"url","name":"Personal","url":"https://example.test/"},
                  {"type":"url","name":"Unsupported","url":"file:///local"}]}]}]}}}
            """#.utf8)
        let result = ChromeBookmarks { $0 == .local ? local : account }
        let plan = try XCTUnwrap(result.bookmarks)
        var space = AvenSpace(name: "Test", profileID: UUID())
        let loose = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")), pinned: true)
        space.tabs.append(loose)
        let bar = AvenFolder(name: "Bar")
        space.folders.append(bar)
        let review = plan.preview(in: space)
        XCTAssertEqual(
            [review.pins, review.duplicates, review.skipped, review.folders, review.reusedFolders], [2, 1, 1, 4, 1])
        XCTAssertEqual(plan.addPins(to: &space), review)
        XCTAssertEqual(space.tabs.first, loose)
        XCTAssertEqual(space.tabs.dropFirst().map(\.title), ["Local", "Personal"])
        XCTAssertEqual(space.folders.map(\.name), ["Bar", "Work", "Links", "Home", "Links"])
        XCTAssertEqual(space.tabs[1].folderID, space.folders[2].id)
        XCTAssertEqual(space.tabs[2].folderID, space.folders[4].id)
        XCTAssertEqual(space.folders[2].parentID, space.folders[1].id)
        XCTAssertEqual(space.folders[4].parentID, space.folders[3].id)
        space.tabs[1].url = try XCTUnwrap(URL(string: "https://current.test/"))
        let saved = space
        let retry = plan.addPins(to: &space)
        XCTAssertEqual([retry.pins, retry.duplicates, retry.skipped, retry.reusedFolders], [0, 3, 1, 0])
        XCTAssertEqual(saved, space)
    }

    func testEveryChromiumReaderDistinguishesEmptyFoldersFromMalformedRoots() throws {
        let space = AvenSpace(name: "Test", profileID: UUID())
        for opera in [false, true] {
            let empty = try BookmarkImport.chromium(tree([]), opera: opera)
            XCTAssertEqual(empty.preview(in: space), BookmarkImport.Summary())
            for json in [
                #"{"roots":{}}"#,
                #"{"roots":{"bookmark_bar":{"type":"url","name":"Root","url":"https://example.test/"}}}"#,
                #"{"roots":{"other":{"type":"folder","name":"Other"}}}"#,
                #"{"roots":{"other":{"type":"folder","name":"Other","children":[{"type":"url","name":"Missing URL"}]}}}"#,
            ] {
                XCTAssertThrowsError(try BookmarkImport.chromium(Data(json.utf8), opera: opera))
            }
        }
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
