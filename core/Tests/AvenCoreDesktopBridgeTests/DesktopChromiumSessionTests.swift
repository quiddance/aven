import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopChromiumSessionTests: XCTestCase {
    // Authored v3 file with one normal window, one pin and a completed snapshot.
    private var fixture: [UInt8] {
        var bytes: [UInt8] = [
            83, 78, 83, 83, 3, 0, 0, 0,
            9, 0, 9, 1, 0, 0, 0, 0, 0, 0, 0,
            9, 0, 0, 1, 0, 0, 0, 8, 0, 0, 0,
            9, 0, 2, 8, 0, 0, 0, 0, 0, 0, 0,
            9, 0, 12, 8, 0, 0, 0, 1, 0, 0, 0,
            41, 0, 6, 36, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 18, 0, 0, 0,
        ]
        bytes += Array("https://page.test/".utf8) + [0, 0, 0, 0, 0, 0]
        bytes += [9, 0, 7, 8, 0, 0, 0, 0, 0, 0, 0, 1, 0, 255]
        return bytes
    }

    func testCancelFailureAndSingleCommitAcrossRestart() throws {
        XCTAssertEqual(desktopBrowserImportSnapshotTime("Tabs_123"), 0)
        XCTAssertEqual(desktopBrowserImportSnapshotTime("Session_123"), 123)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Workspace.json")
        let owner = try DesktopWorkspace(path: file.path)
        let workspace = Unmanaged.passUnretained(owner).toOpaque()
        let original = try XCTUnwrap(owner.snapshot)
        let before = try Data(contentsOf: file)
        let summary: DesktopBrowserSpace = { _, _, _, _, pins, tabs, _, _, _, _ in
            XCTAssertEqual([pins, tabs], [1, 0])
        }
        func add(_ draft: inout UnsafeMutableRawPointer?, _ data: [UInt8]) -> Int32 {
            data.withUnsafeBufferPointer {
                desktopBrowserImportAdd(&draft, 8, "Saved tabs", $0.baseAddress, Int32($0.count), nil, 0, nil, 0)
            }
        }
        var cancelled: UnsafeMutableRawPointer?
        XCTAssertEqual(add(&cancelled, fixture), 1)
        XCTAssertEqual(desktopBrowserImportApply(workspace, cancelled, 0, nil, summary), 1)
        desktopBrowserImportClose(cancelled)
        XCTAssertEqual(before, try Data(contentsOf: file))
        var draft: UnsafeMutableRawPointer?
        defer { desktopBrowserImportClose(draft) }
        XCTAssertEqual(add(&draft, fixture), 1)
        XCTAssertNotEqual(add(&draft, Array(fixture.dropLast())), 1)
        XCTAssertEqual(add(&draft, fixture), 1)
        XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, summary), 0)
        XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, summary), 1)
        XCTAssertEqual(add(&draft, fixture), 0)
        XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 1)
        XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 0)
        let copy = root.appendingPathComponent("Reopened.json")
        try FileManager.default.copyItem(at: file, to: copy)
        let reopened = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
        XCTAssertEqual(reopened.selectedSpaceID, original.selectedSpaceID)
        XCTAssertEqual(reopened.profiles.count, original.profiles.count + 2)
        let added = reopened.spaces.suffix(2)
        XCTAssertEqual(added.map(\.profileID), reopened.profiles.suffix(2).map(\.id))
        XCTAssertTrue(added.allSatisfy { $0.selectedTabID == nil })
        XCTAssertEqual(added.flatMap(\.tabs).map(\.url.host), ["page.test", "page.test"])
        XCTAssertTrue(added.flatMap(\.tabs).allSatisfy(\.pinned))
        XCTAssertEqual(reopened.archivedTabs, original.archivedTabs)
    }
}
