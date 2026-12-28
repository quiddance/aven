import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopFirefoxImportTests: XCTestCase {
    private let saved = """
        {"windows":[{"tabs":[{"pinned":true,"entries":[{"url":"https://pin.test"}]},
          {"entries":[{"url":"https://tab.test"}],"groupId":"g"}],
          "groups":[{"id":"g","name":"Garden"}]},
          {"isPrivate":true,"tabs":[{"entries":[{"url":"https://excluded.test"}]}]}]}
        """
    private let contained = """
        {"windows":[{"tabs":[{"userContextId":2,"entries":[{"url":"https://work.test"}]}]}]}
        """
    private let labels = #"{"identities":[{"public":true,"userContextId":2,"name":"Research"}]}"#

    private func add(_ draft: inout UnsafeMutableRawPointer?, _ json: String) -> Int32 {
        Array(json.utf8).withUnsafeBufferPointer { data in
            Array(labels.utf8).withUnsafeBufferPointer { containers in
                desktopBrowserImportAdd(
                    &draft, 7, "Firefox", data.baseAddress, Int32(data.count),
                    nil, 0, containers.baseAddress, Int32(containers.count))
            }
        }
    }

    private func withWorkspace(_ run: (DesktopWorkspace, UnsafeMutableRawPointer, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Workspace.json")
        let owner = try DesktopWorkspace(path: file.path)
        try run(owner, Unmanaged.passUnretained(owner).toOpaque(), file)
    }

    func testSetupReviewsIsolatedContainersAndPersistsOnlyApprovedTabs() throws {
        try withWorkspace { owner, workspace, file in
            let initial = try XCTUnwrap(owner.snapshot)
            let before = try Data(contentsOf: file)
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            XCTAssertEqual(add(&draft, saved), 1)
            XCTAssertEqual(add(&draft, contained), 1)
            XCTAssertEqual(add(&draft, contained), 1)
            XCTAssertEqual(add(&draft, "{}"), 0)
            XCTAssertEqual(desktopBrowserImportAdd(&draft, 6, "Other", nil, 0, nil, 0, nil, 0), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 0)
            var names = [String]()
            let review = withUnsafeMutablePointer(to: &names) { rows in
                desktopBrowserImportApply(workspace, draft, 2, rows) {
                    sink, _, profile, essentials, pins, tabs, folders, profiles, duplicates, skipped in
                    XCTAssertEqual(
                        [essentials, pins + tabs, folders, profiles, duplicates, skipped], [0, 1, 0, 3, 0, 1])
                    sink?.assumingMemoryBound(to: [String].self).pointee.append(String(cString: profile))
                }
            }
            XCTAssertEqual(review, 1)
            XCTAssertEqual(
                names, ["Firefox · Default", "Firefox · Default", "Firefox · Research", "Firefox · Research (2)"])
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 0)
            let copy = file.deletingLastPathComponent().appendingPathComponent("Restart.json")
            try FileManager.default.copyItem(at: file, to: copy)
            let result = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
            XCTAssertEqual(result.selectedSpaceID, initial.selectedSpaceID)
            XCTAssertEqual(Array(result.spaces.prefix(initial.spaces.count)), initial.spaces)
            let spaces = Array(result.spaces.suffix(4))
            XCTAssertEqual(spaces[0].profileID, spaces[1].profileID)
            XCTAssertTrue(spaces[1].name.contains("Garden"))
            XCTAssertEqual(Set(spaces.map(\.profileID)).count, 3)
            XCTAssertEqual(spaces.flatMap(\.tabs).map(\.pinned), [true, false, false, false])
            XCTAssertEqual(
                spaces.flatMap(\.tabs).compactMap { $0.url.host }, ["pin.test", "tab.test", "work.test", "work.test"])
            for profile in result.profiles {
                XCTAssertEqual(desktopBrowserImportHistory(workspace, draft, profile.id.uuidString), 0)
            }
        }
    }

    func testExistingProfileRequiresOneRegularSourceAndRejectsStaleDestinations() throws {
        try withWorkspace { owner, workspace, file in
            let initial = try XCTUnwrap(owner.snapshot)
            let space = initial.spaces[0]
            let before = try Data(contentsOf: file)
            for sources in [[contained], [saved, saved], [saved, contained]] {
                var draft: UnsafeMutableRawPointer?
                defer { desktopBrowserImportClose(draft) }
                for json in sources { XCTAssertEqual(add(&draft, json), 1) }
                XCTAssertEqual(
                    desktopBrowserImportFirefoxTarget(draft, space.id.uuidString, space.profileID.uuidString), 0)
            }
            XCTAssertEqual(try Data(contentsOf: file), before)
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            XCTAssertEqual(add(&draft, saved), 1)
            XCTAssertEqual(desktopBrowserImportFirefoxTarget(draft, space.id.uuidString, space.profileID.uuidString), 1)
            XCTAssertEqual(add(&draft, saved), 0)
            let review: DesktopBrowserSpace = { _, _, _, _, _, _, _, profiles, _, _ in XCTAssertEqual(profiles, 0) }
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, review), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, review), 1)
            XCTAssertEqual(try Data(contentsOf: file), before)
            let choice: DesktopBrowserSpaceChoice = { _, _, _ in XCTFail("Firefox exposed generic Space choices") }
            let summary: DesktopBrowserSpace = { _, _, _, _, _, _, _, _, _, _ in XCTFail("Unexpected edited plan") }
            XCTAssertEqual(desktopBrowserImportSpaces(draft, -1, 0, nil, choice, summary), 0)
            XCTAssertEqual(desktopBrowserExtensionChoices(draft, nil, 0, nil, summary), 0)
            try owner.mutate { $0.spaces[0].name = "Changed" }
            let renamed = try Data(contentsOf: file)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 0)
            XCTAssertEqual(try Data(contentsOf: file), renamed)
        }
    }

    func testCanceledReviewAndExplicitExistingProfileNeverReplaceExistingSpaces() throws {
        try withWorkspace { owner, workspace, file in
            let initial = try XCTUnwrap(owner.snapshot)
            let space = initial.spaces[0]
            let before = try Data(contentsOf: file)
            for commit in [false, true] {
                var draft: UnsafeMutableRawPointer?
                defer { desktopBrowserImportClose(draft) }
                XCTAssertEqual(add(&draft, saved), 1)
                XCTAssertEqual(
                    desktopBrowserImportFirefoxTarget(draft, space.id.uuidString, space.profileID.uuidString), 1)
                XCTAssertEqual(
                    desktopBrowserImportApply(workspace, draft, 0, nil) { _, _, _, _, _, _, _, _, _, _ in }, 1)
                XCTAssertEqual(try Data(contentsOf: file), before)
                if commit { XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 1) }
            }
            let result = try XCTUnwrap(owner.snapshot)
            XCTAssertEqual(result.profiles, initial.profiles)
            XCTAssertEqual(Array(result.spaces.dropLast(2)), initial.spaces)
            XCTAssertTrue(result.spaces.suffix(2).allSatisfy { $0.profileID == space.profileID })
        }
    }
}
