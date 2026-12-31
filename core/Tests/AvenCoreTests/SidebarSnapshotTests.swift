import AvenCore
import XCTest

final class SidebarSnapshotTests: XCTestCase {
    private func tab(_ title: String, pinned: Bool = false) throws -> AvenTab {
        AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")), title: title, pinned: pinned)
    }

    func testEmptySpaceKeepsStructuralRowsScopedToEachSpace() {
        let space = AvenSpace(name: "Empty", profileID: UUID())
        let empty = SidebarSnapshot(space: space)
        XCTAssertEqual(empty.rows.map(\.content), [.divider, .newTab])
        XCTAssertEqual(empty.rows.map(\.id), SidebarSnapshot(space: space).rows.map(\.id))
        var other = space
        other.id = UUID()
        XCTAssertTrue(Set(empty.rows.map(\.id)).isDisjoint(with: SidebarSnapshot(space: other).rows.map(\.id)))
    }

    func testPinsReorderWithoutChangingIdentityOrSelection() throws {
        var space = Workspace().spaces[0]
        let regular = try tab("Reading")
        var essential = try tab("Mail", pinned: true)
        essential.essential = true
        let one = try tab("Same", pinned: true)
        let two = try tab("Same", pinned: true)
        space.tabs = [regular, one, essential, two]
        space.selectedTabID = regular.id
        var selection = TabSelection()
        selection.click(
            two.id, in: space.id, order: space.selectionOrder(), active: nil, range: false, individual: true)
        let before = SidebarSnapshot(space: space, selection: selection)
        space.pinnedOrder = [.tab(two.id), .tab(one.id)]
        let after = SidebarSnapshot(space: space, selection: selection)
        var reordered = before.rows
        reordered.swapAt(1, 2)
        XCTAssertEqual(after.rows, reordered)
        XCTAssertEqual(
            after.rows.map(\.id.item),
            [
                .tab(essential.id), .tab(two.id), .tab(one.id), .divider, .newTab, .tab(regular.id),
            ])
        guard case .tab(_, .essentials) = after.rows[0].content,
            case .tab(let selected, .pins) = after.rows[1].content,
            case .tab(let active, .tabs) = after.rows[5].content
        else { return XCTFail("Expected Essential, pin and regular placements") }
        XCTAssertTrue(selected.isSelectedForOrganization)
        XCTAssertFalse(selected.isActive)
        XCTAssertTrue(active.isActive)
        XCTAssertFalse(active.isSelectedForOrganization)
        space.id = UUID()
        XCTAssertEqual(SidebarSnapshot(space: space, selection: selection), SidebarSnapshot(space: space))
        space.pinsCollapsed = true
        let collapsed = SidebarSnapshot(space: space)
        XCTAssertTrue(collapsed.pinsCollapsed)
        XCTAssertEqual(collapsed.rows.map(\.id.item), [.tab(essential.id), .divider, .newTab, .tab(regular.id)])
    }

    func testHiddenActiveTabReturnsWithTheSameKeyAfterRenameAndMove() throws {
        var space = Workspace().spaces[0]
        let page = try tab("Draft")
        var folder = AvenFolder(name: "Reading")
        folder.collapsed = true
        space.tabs = [page]
        space.selectedTabID = page.id
        let original = try XCTUnwrap(SidebarSnapshot(space: space).rows.last)
        space.folders = [folder]
        space.tabs[0].pinned = true
        space.tabs[0].folderID = folder.id
        space.tabs[0].customTitle = "Saved"
        let hidden = SidebarSnapshot(space: space)
        XCTAssertEqual(hidden.rows.map(\.id.item), [.folder(folder.id), .divider, .newTab])
        let visible = SidebarSnapshot(space: space, openTabIDs: [page.id])
        let restored = try XCTUnwrap(visible.rows.first { $0.id == original.id })
        guard case .tab(let member, .folder(let parent)) = restored.content else {
            return XCTFail("Expected a visible pin")
        }
        XCTAssertEqual(parent, folder.id)
        XCTAssertEqual(member.title, "Saved")
        XCTAssertTrue(member.isActive)
    }

    func testCollapsedAncestorShowsOnlyOpenBranchAndPreservesDisclosure() throws {
        var space = Workspace().spaces[0]
        var root = AvenFolder(name: "Root")
        root.collapsed = true
        var child = AvenFolder(name: "Child")
        child.parentID = root.id
        var open = try tab("Open", pinned: true)
        open.folderID = child.id
        var hidden = try tab("Hidden", pinned: true)
        hidden.folderID = child.id
        space.folders = [root, child]
        space.tabs = [open, hidden]
        space.selectedTabID = open.id
        let rows = SidebarSnapshot(space: space, openTabIDs: [open.id]).rows
        XCTAssertEqual(rows.map(\.id.item), [.folder(root.id), .folder(child.id), .tab(open.id), .divider, .newTab])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 0, 0])
        guard case .folder(let folder) = rows[1].content, case .tab(let member, .folder(let parent)) = rows[2].content
        else { return XCTFail("Expected child folder and open pin") }
        XCTAssertEqual(folder.parentID, root.id)
        XCTAssertEqual(parent, child.id)
        XCTAssertEqual(folder.path, "Root › Child")
        XCTAssertTrue(folder.isCollapsed)
        XCTAssertFalse(space.folders[1].collapsed)
        XCTAssertTrue(member.isActive)
        space.folders[0].collapsed = false
        let expanded = SidebarSnapshot(space: space)
        XCTAssertEqual(expanded.rows[1].id, rows[1].id)
        XCTAssertEqual(expanded.rows[3].id.item, .tab(hidden.id))
        space.folders[1].parentID = nil
        XCTAssertEqual(SidebarSnapshot(space: space).rows.map(\.depth), [0, 0, 1, 1, 0, 0])
    }

    func testSplitIdentitySurvivesAnchorAndPaneReorderWithInactivePaneSelected() throws {
        var space = Workspace().spaces[0]
        let pin = try tab("Pinned", pinned: true)
        let page = try tab("Page")
        space.tabs = [pin, page]
        space.selectedTabID = page.id
        space.splits = [AvenSplit(tabIDs: [pin.id, page.id], layout: .sideBySide, anchor: pin.id)]
        let selection = TabSelection(spaceID: space.id, ids: [pin.id, UUID()])
        let rows = SidebarSnapshot(space: space, selection: selection).rows
        XCTAssertEqual(rows.map(\.id.item), [.divider, .newTab, .split(space.splits[0].id)])
        guard case .split(_, .sideBySide, let panes) = rows.last?.content else { return XCTFail("Missing split") }
        XCTAssertEqual(panes.map(\.id), space.selectionOrder())
        XCTAssertEqual(panes.map(\.isActive), [false, true])
        XCTAssertEqual(panes.map(\.isSelectedForOrganization), [true, false])
        space.splits[0].tabIDs.reverse()
        space.splits[0].anchor = page.id
        let moved = SidebarSnapshot(space: space, selection: selection).rows
        XCTAssertEqual(rows.map(\.id), moved.map(\.id))
        guard case .split(_, _, let reordered) = moved.last?.content else { return XCTFail("Missing split") }
        XCTAssertEqual(reordered, Array(panes.reversed()))
    }
}
