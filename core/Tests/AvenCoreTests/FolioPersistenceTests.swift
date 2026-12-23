import Foundation
import XCTest

@testable import AvenCore

final class FolioPersistenceTests: XCTestCase {
    private func localTab() throws -> AvenTab {
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "about:blank")), title: "Private drawing")
        tab.folioID = UUID()
        return tab
    }

    func testSpaceExportSkipsLocalTabsAndEmptyFolders() throws {
        var workspace = Workspace()
        let source = workspace.spaces[0]
        let target = try XCTUnwrap(workspace.addSpace(name: "Target", profileID: source.profileID, isPrivate: false))
        workspace.spaces[0].tabs = [try localTab()]
        XCTAssertFalse(workspace.canExportSpace(workspace.spaces[0]))
        XCTAssertFalse(workspace.exportSpace(source.id, toSpace: target))
        let index = try XCTUnwrap(workspace.spaces.firstIndex { $0.id == target })
        XCTAssertTrue(workspace.spaces[index].folders.isEmpty)
        let page = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].tabs.append(page)
        XCTAssertTrue(workspace.exportSpace(source.id, toSpace: target))
        XCTAssertEqual(workspace.spaces[index].tabs.map(\.url), [page.url])
    }

    func testProtectedSnapshotDropsLocalSplitAndTitle() throws {
        var workspace = Workspace()
        let space = workspace.spaces[0]
        XCTAssertTrue(
            workspace.setSpaceProtection(.password, space: space.id, profile: space.profileID, storageVersion: 1))
        workspace.unsealedSpaces.insert(space.id)
        let page = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        let local = try localTab()
        workspace.spaces[0].tabs = [page, local]
        workspace.spaces[0].setSplit([page.id, local.id], layout: .sideBySide)
        workspace.spaces[0].selectedTabID = local.id
        let payload = try ProtectedSpacePayload(workspace: workspace, space: space.id)
        XCTAssertEqual(payload.space.tabs.map(\.id), [page.id])
        XCTAssertEqual(payload.space.selectedTabID, page.id)
        XCTAssertTrue(payload.space.splits.isEmpty)
        let bytes = try JSONEncoder().encode(payload)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("Private drawing"))
        XCTAssertEqual(workspace.spaces[0].selectedTabID, local.id)
    }
}
