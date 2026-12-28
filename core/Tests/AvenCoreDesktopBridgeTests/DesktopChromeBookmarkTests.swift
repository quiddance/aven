import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopChromeBookmarkTests: XCTestCase {
    private func tree(_ names: [String]) -> String {
        let children = names.map {
            #"{"type":"url","name":"\#($0)","url":"https://\#($0).example/"}"#
        }.joined(separator: ",")
        return #"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[\#(children)]}}}"#
    }

    private func parse(_ local: String?, _ account: String?, mask: Int32) -> UnsafeMutableRawPointer? {
        var bits: Int32 = -1
        let result = Array((local ?? "").utf8).withUnsafeBufferPointer { first in
            Array((account ?? "").utf8).withUnsafeBufferPointer { second in
                parseDesktopChromeBookmarks(
                    local == nil ? nil : first.baseAddress, Int32(first.count),
                    account == nil ? nil : second.baseAddress, Int32(second.count), &bits)
            }
        }
        XCTAssertEqual(bits, mask)
        return result
    }

    func testStoreIsolationAndBoundedReads() {
        let data = tree(["ok"])
        for pair in [(data, nil, 1), (nil, data, 2), (data, "{", 1), ("{}", data, 2), (tree([]), data, 3)]
            as [(String?, String?, Int32)]
        {
            let handle = parse(pair.0, pair.1, mask: pair.2)
            XCTAssertNotNil(handle)
            closeDesktopBookmarks(handle)
        }
        XCTAssertNil(parse("{", "{}", mask: 0))
        var mask: Int32 = -1
        var byte: UInt8 = 0
        XCTAssertNil(parseDesktopChromeBookmarks(&byte, 16 * 1024 * 1024 + 1, nil, -1, &mask))
        XCTAssertEqual(mask, 0)
    }

    func testProfilePlanKeepsReadableSiblingsAndNeverAddsAnEmptyDestination() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try importProfiles(into: file)
        let saved = try XCTUnwrap(DesktopWorkspace(path: file.path).snapshot)
        let spaces = saved.spaces.suffix(2)
        XCTAssertEqual(spaces.map { $0.tabs.map(\.title) }, [["one", "same", "two"], ["same"]])
        XCTAssertEqual(spaces.map { $0.folders.count }, [1, 1])
        XCTAssertEqual(Set(spaces.map(\.profileID)).count, 2)
    }

    private func importProfiles(into file: URL) throws {
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let workspace = Unmanaged.passUnretained(owner).toOpaque()
        let before = try Data(contentsOf: file)
        var batch: UnsafeMutableRawPointer?
        defer { desktopBrowserImportClose(batch) }
        func add(_ name: String, _ plan: UnsafeMutableRawPointer?) -> Int32 {
            defer { closeDesktopBookmarks(plan) }
            return desktopBrowserImportAdd(&batch, 5, name, nil, 0, nil, 0, nil, 0, plan)
        }
        XCTAssertEqual(add("Empty", parse(tree([]), nil, mask: 1)), 3)
        XCTAssertNil(batch)
        XCTAssertEqual(add("Default", parse(tree(["one", "same"]), tree(["same", "two"]), mask: 3)), 1)
        XCTAssertEqual(add("Other", parse("{", tree(["same"]), mask: 2)), 1)
        XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 0, nil) { _, _, _, _, _, _, _, _, _, _ in }, 1)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 1, nil, nil), 1)
    }

    func testAppendReviewAndCommitUseTheSamePlan() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let workspace = Unmanaged.passUnretained(owner).toOpaque()
        let space = try XCTUnwrap(owner.snapshot?.spaces.first)
        let plan = try XCTUnwrap(parse(tree(["a", "b"]), tree(["b", "c"]), mask: 3))
        defer { closeDesktopBookmarks(plan) }
        func apply(_ commit: Int32) -> Int32 {
            applyDesktopBookmarks(workspace, plan, space.id.uuidString, space.profileID.uuidString, commit, nil) {
                _, pins, folders, duplicates, skipped in
                XCTAssertEqual([pins, folders, duplicates, skipped], [3, 1, 1, 0])
            }
        }
        XCTAssertEqual(apply(0), 1)
        XCTAssertEqual(owner.snapshot?.spaces.first, space)
        XCTAssertEqual(apply(1), 1)
        XCTAssertEqual(apply(1), 0)
        XCTAssertEqual(owner.snapshot?.spaces.first?.tabs.suffix(3).map(\.title), ["a", "b", "c"])
    }
}
