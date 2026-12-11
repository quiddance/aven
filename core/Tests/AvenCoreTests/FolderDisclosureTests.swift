import AvenCore
import XCTest

final class FolderDisclosureTests: XCTestCase {
    func testCollapsedFoldersShowOnlyOpenStandalonePinsInSavedOrder() throws {
        var workspace = fixture()
        let folder = workspace.spaces[0].folders[0]
        let ids = workspace.spaces[0].tabs.map(\.id)
        let open: Set<UUID> = [ids[0], ids[2], UUID()]
        let space = workspace.spaces[0]
        XCTAssertEqual(space.sidebarFolderTabs(folder, openTabIDs: open).map(\.id), [ids[0], ids[2]])
        XCTAssertEqual(space.sidebarTabIDs(openTabIDs: open), [ids[0], ids[2], ids[3]])
        XCTAssertEqual(space.selectionOrder(openTabIDs: open), [ids[0], ids[2], ids[3]])
        XCTAssertEqual(space.selectionOrder(includingHidden: true, openTabIDs: open), ids)
        XCTAssertEqual(
            workspace.tabMenuRows(inSpace: space, selectedTab: ids[2], openTabIDs: open).map(\.id),
            [ids[0], ids[2], ids[3]])
        XCTAssertEqual(space.sidebarTabIDs, [ids[3]], "Clients without runtime state keep their existing projection")

        XCTAssertTrue(workspace.toggleFolder(folder.id, inSpace: space.id))
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: open), ids)
        XCTAssertTrue(workspace.toggleFolder(folder.id, inSpace: space.id))
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: open), [ids[0], ids[2], ids[3]])
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        XCTAssertTrue(restored.spaces[0].folders[0].collapsed)
        XCTAssertEqual(restored.spaces[0].sidebarTabIDs, [ids[3]], "Runtime visibility is not persisted")
        XCTAssertEqual(restored.spaces[0].tabs, space.tabs)
    }

    func testPartialRowsParticipateInNumberedAndSequentialNavigation() {
        let workspace = fixture(), ids = workspace.spaces[0].tabs.map(\.id)
        let open: Set<UUID> = [ids[1]]
        for (command, selected, expected) in [
            (BrowserCommand.numberedTabs[0], ids[3], ids[1]),
            (.nextTab, ids[3], ids[1]), (.previousTab, ids[3], ids[1]), (.lastTab, ids[1], ids[3]),
        ] {
            guard case .tab(let target) = workspace.navigationShortcut(command, selectedTab: selected, openTabIDs: open)
            else {
                return XCTFail("Expected tab navigation")
            }
            XCTAssertEqual(target, expected)
        }
    }

    func testSpaceDisclosureAndSplitsDoNotDuplicateOrExposeHiddenPins() {
        var workspace = fixture()
        let ids = workspace.spaces[0].tabs.map(\.id)
        _ = workspace.spaces[0].applySplit(
            [ids[1], ids[3]], layout: .automatic(tileCount: 2), focus: ids[1], beside: nil)
        let space = workspace.spaces[0], open = Set(ids)
        XCTAssertEqual(space.sidebarFolderTabs(space.folders[0], openTabIDs: open).map(\.id), [ids[0], ids[2]])
        XCTAssertEqual(Set(space.selectionOrder(openTabIDs: open)), open)
        XCTAssertEqual(space.selectionOrder(openTabIDs: open).count, ids.count)
        workspace.spaces[0].pinsCollapsed = true
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: open), [ids[1]])
        XCTAssertEqual(
            SidebarRows(space: workspace.spaces[0], manager: true, openTabIDs: open).pins,
            [.folder(space.folders[0].id), .tab(ids[0]), .tab(ids[2]), .pinsEnd])
    }

    func testLiveRefreshKeepsOpenEntriesPartialAndNewEntriesHidden() throws {
        var workspace = Workspace()
        let spaceID = workspace.selectedSpaceID
        let folderID = try XCTUnwrap(workspace.configureLiveFolder(.init(service: .github), inSpace: spaceID))
        let source = try XCTUnwrap(workspace.spaces[0].folders[0].live)
        let items = (0..<3).map {
            LiveFolderItem(
                key: "pr:\($0)", url: URL(string: "https://example.test/pr/\($0)")!, title: "Review \($0)", reasons: [])
        }
        XCTAssertTrue(
            workspace.refreshLiveFolder(
                folderID, inSpace: spaceID, revision: source.revision, items: Array(items.prefix(2)), openTabs: []))
        workspace.spaces[0].folders[0].collapsed = true
        let opened = workspace.spaces[0].tabs[0].id
        XCTAssertTrue(
            workspace.refreshLiveFolder(
                folderID, inSpace: spaceID, revision: source.revision, items: items, openTabs: [opened]))
        XCTAssertTrue(workspace.spaces[0].folders[0].collapsed)
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: [opened]), [opened])
        XCTAssertTrue(workspace.spaces[0].sidebarTabIDs(openTabIDs: []).isEmpty)
    }

    private func fixture() -> Workspace {
        var workspace = Workspace()
        var folder = AvenFolder(name: "Projects")
        folder.collapsed = true
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].tabs = (0..<4).map { index in
            var tab = AvenTab(url: URL(string: "https://example.test/\(index)")!, pinned: index < 3)
            if index < 3 { tab.folderID = folder.id }
            return tab
        }
        workspace.spaces[0].selectedTabID = workspace.spaces[0].tabs.last?.id
        return workspace
    }
}
