import AvenCore
import XCTest

final class TabSelectionTests: XCTestCase {
    func testInclusiveRangesUseVisualOrderInEitherDirectionAndCommandTogglesIndividuals() {
        let space = UUID(), ids = (0..<6).map { _ in UUID() }
        var selection = TabSelection()
        selection.click(ids[4], in: space, order: ids, active: ids[1], range: true, individual: false)
        XCTAssertEqual(selection.ids, Set(ids[1...4]))
        selection.click(ids[0], in: space, order: ids, active: ids[3], range: true, individual: false)
        XCTAssertEqual(selection.ids, Set(ids[0...3]))
        selection.click(ids[2], in: space, order: ids, active: ids[3], range: false, individual: true)
        XCTAssertEqual(selection.ids, Set([ids[0], ids[1], ids[3]]))
        selection.click(ids[5], in: space, order: ids, active: ids[3], range: true, individual: true)
        XCTAssertEqual(selection.ids, Set([ids[0], ids[1], ids[3], ids[4], ids[5]]))
        selection.retain([ids[1], ids[5]], in: space)
        XCTAssertEqual(selection.ids, Set([ids[1], ids[5]]))
        selection.retain(Set(ids), in: UUID())
        XCTAssertEqual(selection, TabSelection())
        selection.click(ids[5], in: space, order: ids, active: ids[0], range: false, individual: true)
        XCTAssertEqual(selection.ids, Set([ids[0], ids[5]]))
    }

    func testSelectionOrderCombinesEssentialsPinsExpandedFoldersAndSplitPanes() {
        var workspace = fixture()
        var folder = AvenFolder(name: "Folder")
        folder.collapsed = true
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].tabs[0].pinned = true
        workspace.spaces[0].tabs[0].essential = true
        workspace.spaces[0].tabs[1].pinned = true
        workspace.spaces[0].tabs[2].pinned = true
        workspace.spaces[0].tabs[2].folderID = folder.id
        let ids = workspace.spaces[0].tabs.map(\.id)
        _ = workspace.spaces[0].applySplit(
            [ids[3], ids[4]], layout: .automatic(tileCount: 2), focus: ids[3], beside: nil)
        XCTAssertEqual(workspace.spaces[0].selectionOrder(), [ids[0], ids[1], ids[3], ids[4]])
        XCTAssertEqual(workspace.spaces[0].selectionOrder(includingHidden: true), ids)
    }

    func testReorderingPartialSplitMovesOnlySelectedPanesInVisualOrder() throws {
        var workspace = fixture()
        let ids = workspace.spaces[0].tabs.map(\.id)
        let panes = Array(ids.prefix(3))
        _ = workspace.spaces[0].applySplit(
            panes, layout: .automatic(tileCount: 3), focus: ids[0], beside: nil)
        XCTAssertEqual(workspace.spaces[0].splits.first?.anchor, ids[0])
        for pane in panes {
            let result = try plan([pane, ids[3]], in: workspace, placement: .tabs)
            let remaining = panes.filter { $0 != pane }
            let space = result.workspace.spaces[0]
            XCTAssertEqual(space.splits.first?.tabIDs, remaining)
            XCTAssertEqual(space.selectionOrder(includingHidden: true), remaining + [ids[4], pane, ids[3]])
            try result.workspace.validate()
        }
        let whole = try plan(panes, in: workspace, placement: .tabs)
        XCTAssertEqual(whole.workspace.spaces[0].splits.first?.tabIDs, panes)
        XCTAssertEqual(whole.workspace.spaces[0].selectionOrder(includingHidden: true), [ids[3], ids[4]] + panes)
        try whole.workspace.validate()
    }

    func testMixedPinsAndTabsMoveAsOneOrderedBlockAndKeepTheirIdentities() throws {
        let workspace = fixture(), ids = workspace.spaces[0].tabs.map(\.id)
        let folder = AvenFolder(name: "Reading")
        var source = workspace
        source.spaces[0].folders = [folder]
        source.spaces[0].tabs[1].pinned = true
        let plan = try plan([ids[1], ids[3]], in: source, placement: .folder(folder.id), before: ids[4])
        XCTAssertEqual(source.spaces[0].tabs.map(\.id), ids, "Planning must not mutate the source")
        XCTAssertEqual(plan.workspace.spaces[0].tabs.map(\.id), [ids[0], ids[2], ids[1], ids[3], ids[4]])
        XCTAssertEqual(plan.workspace.spaces[0].tabs.filter { $0.folderID == folder.id }.map(\.id), [ids[1], ids[3]])
        XCTAssertTrue(plan.replacements.isEmpty)
        try plan.workspace.validate()
    }

    func testFullEssentialsAndLiveMembershipRejectTheEntireBatch() throws {
        var workspace = fixture()
        let ids = workspace.spaces[0].tabs.map(\.id)
        workspace.spaces[0].tabs += (0..<11).map { _ in
            var tab = AvenTab(url: URL(string: "https://example.test/essential")!, pinned: true)
            tab.essential = true
            return tab
        }
        let request = TabBatchTransfer(
            ids: [ids[0], ids[1]], destination: workspace.selectedSpaceID, placement: .essentials, before: nil)
        guard case .rejected(.essentialsFull) = request.decide(in: workspace, isPrivate: false) else {
            return XCTFail("Reject all when two arrivals cannot fit")
        }
        let folderID = try XCTUnwrap(
            workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: workspace.selectedSpaceID))
        let source = try XCTUnwrap(workspace.spaces[0].folders.first(where: { $0.id == folderID })?.live)
        XCTAssertTrue(
            workspace.refreshLiveFolder(
                folderID, inSpace: workspace.selectedSpaceID, revision: source.revision,
                items: [
                    LiveFolderItem(
                        key: "pr:1", url: URL(string: "https://example.test/pr/1")!, title: "Review",
                        reasons: ["Review requested"])
                ], openTabs: []))
        let managed = try XCTUnwrap(workspace.spaces[0].tabs.first(where: { $0.liveItem != nil }))
        let mixed = TabBatchTransfer(
            ids: [ids[0], managed.id], destination: workspace.selectedSpaceID, placement: .pins, before: nil)
        guard case .rejected(.unavailable) = mixed.decide(in: workspace, isPrivate: false) else {
            return XCTFail("An unrelated tab must not move before a managed entry is refused")
        }
        XCTAssertNil(workspace.spaces[0].tabs.first(where: { $0.id == ids[0] })?.folderID)
        XCTAssertFalse(workspace.spaces[0].tabs.first(where: { $0.id == ids[0] })!.pinned)
    }

    func testMovingSplitPanesToEssentialsDissolvesTheirSplitWithoutLosingTabs() throws {
        var workspace = fixture()
        let ids = workspace.spaces[0].tabs.map(\.id)
        _ = workspace.spaces[0].applySplit(
            Array(ids[0...2]), layout: .automatic(tileCount: 3), focus: ids[0], beside: nil)
        let plan = try plan(Array(ids[0...1]), in: workspace, placement: .essentials)
        XCTAssertEqual(plan.workspace.spaces[0].tabs.filter(\.isEssential).map(\.id), Array(ids[0...1]))
        XCTAssertTrue(plan.workspace.spaces[0].splits.isEmpty)
        XCTAssertEqual(Set(plan.workspace.spaces[0].tabs.map(\.id)), Set(ids))
        try plan.workspace.validate()
    }

    func testCrossProfileBatchRekeysInheritedTabsAndPublishesOncePerWindow() throws {
        var workspace = fixture()
        let ids = workspace.spaces[0].tabs.map(\.id)
        workspace.spaces[0].tabs[1].profileID = workspace.spaces[0].profileID
        let profile = AvenProfile(name: "Other")
        workspace.profiles.append(profile)
        let destination = AvenSpace(name: "Other", profileID: profile.id)
        workspace.spaces.append(destination)
        let request = TabBatchTransfer(
            ids: Array(ids[0...1]), destination: destination.id, placement: .pins, before: nil)
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false) else {
            return XCTFail("Valid group")
        }
        XCTAssertEqual(Set(plan.replacements.keys), [ids[0]])
        let session = BrowserSession<String>(workspace: workspace)
        let other = session.openWindow()
        var publications = 0
        session.observeWorkspace(in: other) { _ in publications += 1 }
        session.transferTabs(plan, in: session.primaryWindowID)
        XCTAssertEqual(publications, 1)
        XCTAssertEqual(session.snapshot(in: other)?.spaces[1].tabs.map(\.id), [plan.replacements[ids[0]]!, ids[1]])
        try XCTUnwrap(session.snapshot(in: session.primaryWindowID)).validate()
    }

    func testBatchCloseSelectsSurvivorsOnlyInAffectedSpacesAndSkipsResetPins() throws {
        var workspace = fixture()
        var pin = workspace.spaces[0].tabs[4]
        pin.pinned = true
        pin.pinnedURL = pin.url
        workspace.spaces[0].tabs[4] = pin
        var other = AvenSpace(name: "Second", profileID: workspace.profiles[0].id)
        other.tabs = [AvenTab(url: pin.url)]
        other.selectedTabID = other.tabs[0].id
        workspace.spaces.append(other)
        let untouched = fixture().spaces[0]
        workspace.spaces.append(untouched)
        let ids = [workspace.spaces[0].tabs[0].id, pin.id, other.tabs[0].id]
        let batch = TabBatchClose(ids: ids, in: workspace.spaces)
        XCTAssertEqual(batch.affectedSpaces, [workspace.spaces[0].id, other.id])
        XCTAssertFalse(batch.tabForClose(pin, unloadedPin: true).pinned)
        XCTAssertTrue(batch.tabForClose(pin, unloadedPin: false).pinned)
        let expected = workspace.spaces[0].tabs[3].id
        for id in ids {
            let index = try XCTUnwrap(workspace.tabLocation(id))
            let tab = workspace.spaces[index.space].tabs[index.tab]
            XCTAssertNotNil(workspace.finishClosing(batch.tabForClose(tab, unloadedPin: false), selectNext: false))
        }
        for index in workspace.spaces.indices { batch.selectSurvivor(in: &workspace.spaces[index]) }
        XCTAssertEqual(workspace.spaces[0].selectedTabID, expected)
        XCTAssertNil(workspace.spaces[1].selectedTabID)
        XCTAssertEqual(workspace.spaces[2], untouched)
    }

    private func fixture() -> Workspace {
        var workspace = Workspace()
        workspace.spaces[0].tabs = (0..<5).map {
            AvenTab(url: URL(string: "https://example.test/\($0)")!, title: "Tab \($0)")
        }
        workspace.spaces[0].selectedTabID = workspace.spaces[0].tabs[0].id
        return workspace
    }

    private func plan(_ ids: [UUID], in workspace: Workspace, placement: TabPlacement, before: UUID? = nil) throws
        -> TabBatchTransfer.Plan
    {
        let request = TabBatchTransfer(
            ids: ids, destination: workspace.selectedSpaceID, placement: placement, before: before)
        guard case .ready(let result) = request.decide(in: workspace, isPrivate: false) else { throw Refused() }
        return result
    }

    private struct Refused: Error {}
}
