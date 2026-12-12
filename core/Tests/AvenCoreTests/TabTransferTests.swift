import AvenCore
import Foundation
import XCTest

final class TabTransferTests: XCTestCase {
    private func fixture() -> (Workspace, AvenTab, AvenSpace) {
        var workspace = Workspace()
        let tab = AvenTab(url: URL(string: "https://example.test")!, title: "Source")
        let profile = AvenProfile(name: "Work")
        let destination = AvenSpace(name: "Work", profileID: profile.id)
        workspace.profiles.append(profile)
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        workspace.spaces.append(destination)
        return (workspace, tab, destination)
    }

    func testFullEssentialsRejectsAnArrivalAndAllowsReorderOrNoOp() {
        var (workspace, tab, destination) = fixture()
        workspace.spaces[1].tabs = (0..<AvenSpace.essentialsLimit).map { _ in
            var pin = AvenTab(url: tab.url, pinned: true)
            pin.essential = true
            return pin
        }
        let arrival = TabTransfer(
            tabID: tab.id, destinationID: destination.id, placement: .essentials, before: nil, activate: false)
        XCTAssertEqual(arrival.decide(in: workspace, isPrivate: false, hasLivePage: true), .rejected(.essentialsFull))
        let first = workspace.spaces[1].tabs[0].id
        let reorder = TabTransfer(
            tabID: first, destinationID: destination.id, placement: .essentials, before: nil, activate: false)
        guard case .ready(let plan) = reorder.decide(in: workspace, isPrivate: false, hasLivePage: true)
        else { return XCTFail("An existing Essential can move in a full grid") }
        let moving = plan.removeTab(from: &workspace)
        plan.insertTab(moving, replacementID: UUID(), in: &workspace)
        XCTAssertEqual(workspace.spaces[1].tabs.last?.id, first)
        XCTAssertEqual(workspace.spaces[1].tabs.count, AvenSpace.essentialsLimit)
        let selfAnchor = TabTransfer(
            tabID: first, destinationID: destination.id, placement: .essentials, before: first, activate: false)
        XCTAssertEqual(selfAnchor.decide(in: workspace, isPrivate: false, hasLivePage: true), .unchanged)
    }

    func testCrossProfileApprovalRevalidatesDestinationAndCommitsWithNewIdentity() throws {
        var (workspace, tab, destination) = fixture()
        let original = workspace
        let request = TabTransfer(
            tabID: tab.id, destinationID: destination.id, placement: .pins, before: UUID(), activate: true)
        guard case .needsUnload(let sourceID) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
        else { return XCTFail("A live inherited page needs unload approval") }
        XCTAssertEqual(workspace, original)
        var removed = workspace
        removed.spaces.removeLast()
        XCTAssertEqual(
            request.decide(in: removed, isPrivate: false, hasLivePage: true, approvedSource: sourceID),
            .rejected(.unavailable))
        XCTAssertEqual(removed.spaces[0].tabs, [tab])
        guard
            case .ready(let plan) = request.decide(
                in: workspace, isPrivate: false, hasLivePage: true, approvedSource: sourceID)
        else { return XCTFail("Approval commits against the current workspace") }
        let replacement = UUID()
        let moving = plan.removeTab(from: &workspace)
        plan.insertTab(moving, replacementID: replacement, in: &workspace)
        XCTAssertNil(workspace.spaces[0].selectedTabID)
        XCTAssertEqual(workspace.spaces[1].tabs.map(\.id), [replacement])
        XCTAssertEqual(workspace.spaces[1].tabs.first?.pinnedURL, tab.url)
        XCTAssertEqual(workspace.spaces[1].selectedTabID, replacement)
        XCTAssertEqual(workspace.selectedSpaceID, destination.id)
        try workspace.validate()
    }

    func testExplicitProfileKeepsTabIdentityAndBackgroundSelection() throws {
        var (workspace, tab, destination) = fixture()
        tab.profileID = workspace.spaces[0].profileID
        workspace.spaces[0].tabs = [tab]
        let request = TabTransfer(
            tabID: tab.id, destinationID: destination.id, placement: .tabs, before: nil, activate: false)
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
        else { return XCTFail("An explicitly bound page can transfer directly") }
        let source = workspace.selectedSpaceID
        let moving = plan.removeTab(from: &workspace)
        plan.insertTab(moving, replacementID: UUID(), in: &workspace)
        XCTAssertEqual(workspace.spaces[1].tabs, [tab])
        XCTAssertEqual(workspace.selectedSpaceID, source)
        XCTAssertNil(workspace.spaces[1].selectedTabID)
        try workspace.validate()
    }

    func testSameSpacePinTransferKeepsSplitAndBackingRowWhenInsertedAtTheSamePosition() throws {
        let (initial, anchor, _) = fixture()
        var workspace = initial
        let pane = AvenTab(url: try XCTUnwrap(URL(string: "https://other.example.test")), title: "Other pane")
        let tail = AvenTab(url: anchor.url, title: "Later tab")
        let split = AvenSplit(tabIDs: [anchor.id, pane.id], layout: .sideBySide, anchor: anchor.id)
        workspace.spaces[0].tabs = [anchor, pane, tail]
        workspace.spaces[0].splits = [split]
        let spaceID = workspace.spaces[0].id

        for placement in [TabPlacement.pins, .tabs] {
            let request = TabTransfer(
                tabID: anchor.id, destinationID: spaceID, placement: placement, before: pane.id, activate: false)
            guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
            else { return XCTFail("Same-Space pin changes do not require a new page.") }
            XCTAssertFalse(plan.replacesIdentity)
            XCTAssertFalse(plan.movesBetweenSpaces)
            workspace = try XCTUnwrap(plan.applying(to: workspace, replacementID: anchor.id, hasLivePage: true))
            let result = workspace.spaces[0]
            XCTAssertEqual(result.tabs.map(\.id), [anchor.id, pane.id, tail.id])
            XCTAssertEqual(result.sidebarTabIDs, [anchor.id, tail.id])
            XCTAssertEqual(result.splits, [split])
            XCTAssertEqual(result.selectedTabID, anchor.id)
            XCTAssertEqual(result.tabs[0].url, anchor.url)
            XCTAssertEqual(result.tabs[0].pinned, placement == .pins)
            XCTAssertEqual(result.tabs[0].pinnedURL, placement == .pins ? anchor.url : nil)
            XCTAssertEqual(result.tabs[0].pinnedTitle, placement == .pins ? anchor.title : nil)
            try workspace.validate()
        }
    }

    func testImmediateVetoAndDeferredApprovalsAreScopedToTheRequestAndPage() throws {
        var requests = TabUnloadRequests()
        let tab = UUID()
        let denied = try XCTUnwrap(requests.begin(for: tab))
        XCTAssertFalse(requests.finish(denied, for: tab, allowed: false, samePage: true))
        XCTAssertFalse(requests.finish(denied, for: tab, allowed: true, samePage: true))

        let first = try XCTUnwrap(requests.begin(for: tab))
        XCTAssertNil(requests.begin(for: tab))
        XCTAssertTrue(requests.finish(first, for: tab, allowed: true, samePage: true))

        let discarded = try XCTUnwrap(requests.begin(for: tab))
        requests.cancel(for: tab)
        let second = try XCTUnwrap(requests.begin(for: tab))
        XCTAssertFalse(requests.finish(discarded, for: tab, allowed: true, samePage: true))
        XCTAssertFalse(requests.finish(second, for: tab, allowed: true, samePage: false))

        let third = try XCTUnwrap(requests.begin(for: tab))
        XCTAssertTrue(requests.finish(third, for: tab, allowed: true, samePage: true))
        XCTAssertFalse(requests.finish(third, for: tab, allowed: true, samePage: true))
    }

    func testGroupingRequiresACurrentRootPinAndUsesTheTransferPlacement() throws {
        var (workspace, tab, destination) = fixture()
        let pin = AvenTab(url: tab.url, title: "Pinned", pinned: true)
        workspace.spaces[1].tabs = [pin]
        let grouping = try XCTUnwrap(TabGrouping(moving: tab.id, beside: pin.id, name: " Group ", in: workspace))
        XCTAssertTrue(grouping.replacesIdentity)
        let folder = grouping.addFolder(to: &workspace)
        XCTAssertEqual(workspace.spaces[1].folders.first?.name, "Group")
        let request = TabTransfer(
            tabID: pin.id, destinationID: destination.id, placement: .folder(folder), before: nil, activate: false)
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
        else { return XCTFail("A root pin can move into its new folder") }
        let moving = plan.removeTab(from: &workspace)
        plan.insertTab(moving, replacementID: pin.id, in: &workspace)
        XCTAssertEqual(workspace.spaces[1].tabs.first?.folderID, folder)
        XCTAssertNil(TabGrouping(moving: tab.id, beside: pin.id, name: "Duplicate", in: workspace))
    }
}
