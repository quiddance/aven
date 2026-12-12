import Foundation
import XCTest

@testable import AvenCore

final class PinnedOrderTests: XCTestCase {
    private func fixture() -> (Workspace, UUID, UUID, [UUID]) {
        var workspace = Workspace()
        let a = AvenFolder(name: "A"), b = AvenFolder(name: "B")
        var tabs = (0..<4).map { AvenTab(url: URL(string: "https://example.test/\($0)")!, pinned: true) }
        tabs[1].folderID = a.id; tabs[2].folderID = a.id
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].folders = [a, b]
        return (workspace, a.id, b.id, tabs.map(\.id))
    }

    private func move(_ id: UUID, in workspace: inout Workspace, before: UUID? = nil, folder: UUID? = nil) throws {
        let request = TabTransfer(
            tabID: id, destinationID: workspace.spaces[0].id, placement: .pins, before: before, activate: false,
            beforeFolder: folder)
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: false) else {
            return XCTFail("Expected a valid root pin move")
        }
        workspace = try XCTUnwrap(plan.applying(to: workspace, replacementID: UUID(), hasLivePage: false))
        try workspace.validate()
    }

    func testPinsStayBetweenFoldersAndRoundTripWithoutChangingLegacyOrder() throws {
        var (workspace, a, b, ids) = fixture()
        XCTAssertNil(workspace.spaces[0].pinnedOrder)
        XCTAssertEqual(workspace.spaces[0].pinnedItems, [.tab(ids[0]), .tab(ids[3]), .folder(a), .folder(b)])
        let savedPin = workspace.spaces[0].tabs[2]
        try move(ids[2], in: &workspace, folder: b)
        XCTAssertEqual(
            workspace.spaces[0].pinnedItems, [.tab(ids[0]), .tab(ids[3]), .folder(a), .tab(ids[2]), .folder(b)])
        let moved = try XCTUnwrap(workspace.spaces[0].tabs.first { $0.id == ids[2] })
        XCTAssertNil(moved.folderID)
        XCTAssertEqual(moved.pinnedURL, savedPin.pinnedURL)
        XCTAssertEqual(moved.id, savedPin.id)
        try move(ids[0], in: &workspace)
        XCTAssertEqual(workspace.spaces[0].pinnedItems.last, .tab(ids[0]))
        try move(ids[1], in: &workspace, folder: a)
        XCTAssertEqual(
            workspace.spaces[0].pinnedItems,
            [.tab(ids[3]), .tab(ids[1]), .folder(a), .tab(ids[2]), .folder(b), .tab(ids[0])])
        let restored = try WorkspaceSnapshot.decode(WorkspaceSnapshot.encode(workspace, includeSessionHistory: true))
            .workspace
        XCTAssertEqual(restored, workspace)
        XCTAssertEqual(restored.spaces[0].selectionOrder(), [ids[3], ids[1], ids[2], ids[0]])
        XCTAssertEqual(
            SidebarRows(space: restored.spaces[0], manager: false).items,
            [
                .tab(ids[3]), .tab(ids[1]), .folder(a), .tab(ids[2]), .folder(b), .tab(ids[0]), .pinsEnd, .divider,
                .newTab,
            ])
        XCTAssertEqual(
            try WorkspaceSnapshot.decode(WorkspaceSnapshot.export(workspace)).workspace.spaces[0].pinnedOrder,
            workspace.spaces[0].pinnedOrder)
    }

    func testBatchMovesKeepOrderAndRejectStaleFolderAnchorsWithoutPartialMutation() throws {
        var (workspace, a, b, ids) = fixture()
        let request = TabBatchTransfer(
            ids: [ids[1], ids[2]], destination: workspace.spaces[0].id, placement: .pins, before: nil, beforeFolder: b)
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false) else { return XCTFail() }
        workspace = plan.workspace
        XCTAssertEqual(
            workspace.spaces[0].pinnedItems,
            [.tab(ids[0]), .tab(ids[3]), .folder(a), .tab(ids[1]), .tab(ids[2]), .folder(b)])
        XCTAssertTrue(
            workspace.spaces[0].tabs.filter { [ids[1], ids[2]].contains($0.id) }.allSatisfy { $0.folderID == nil })
        workspace.spaces[0].folders.removeAll { $0.id == b }
        let original = workspace
        guard case .rejected = request.decide(in: workspace, isPrivate: false) else { return XCTFail() }
        XCTAssertEqual(workspace, original)
        try workspace.validate()
    }

    func testRemovingFolderAndReplacingProfilePreserveInterleavedPositions() throws {
        var (workspace, a, b, ids) = fixture()
        try move(ids[0], in: &workspace, folder: b)
        let expected: [AvenSpace.PinnedItem] = [.tab(ids[3]), .folder(a), .tab(ids[0]), .folder(b)]
        XCTAssertEqual(workspace.spaces[0].pinnedItems, expected)
        XCTAssertTrue(workspace.removeFolder(a, inSpace: workspace.spaces[0].id))
        XCTAssertEqual(
            workspace.spaces[0].pinnedItems, [.tab(ids[3]), .tab(ids[1]), .tab(ids[2]), .tab(ids[0]), .folder(b)])
        let profile = AvenProfile(name: "New profile")
        workspace.profiles.append(profile)
        let replaced = Dictionary(uniqueKeysWithValues: workspace.changeSpaceProfile(at: 0, to: profile.id))
        let remapped: [AvenSpace.PinnedItem] = try [ids[3], ids[1], ids[2], ids[0]].map {
            .tab(try XCTUnwrap(replaced[$0]))
        }
        XCTAssertEqual(workspace.spaces[0].pinnedItems, remapped + [.folder(b)])
        let previous = try XCTUnwrap(replaced[ids[0]])
        let beforeNavigation = workspace.spaces[0].pinnedItems
        let replacement = try XCTUnwrap(
            workspace.replaceNavigationTab(
                previous, url: URL(string: "https://example.test/new-profile")!, profile: nil, webLink: false,
                visitedAt: Date()))
        XCTAssertEqual(
            workspace.spaces[0].pinnedItems,
            beforeNavigation.map { $0 == .tab(previous) ? .tab(replacement.id) : $0 })
        try workspace.validate()
        let additions = BrowserOrganizationImport.additions(
            organization: .init(spaces: [.init(space: workspace.spaces[0], profile: "source")], skipped: 0),
            profiles: [("source", "Imported")], includingSpaces: true)
        XCTAssertEqual(additions.spaces[0].pinnedItems.count, 5)
        XCTAssertEqual(additions.spaces[0].pinnedItems.last, .folder(additions.spaces[0].folders[0].id))
        XCTAssertTrue(
            try XCTUnwrap(additions.spaces[0].pinnedOrder).allSatisfy {
                additions.spaces[0].defaultPinnedItems.contains($0)
            })
    }

    func testInvalidOrderIsRejectedAndRemovingItemsPrunesTheirReferences() throws {
        var (workspace, a, _, ids) = fixture()
        workspace.spaces[0].pinnedOrder = [.folder(a), .tab(ids[0])]
        workspace.spaces[0].tabs.removeAll { $0.id == ids[0] }
        XCTAssertEqual(workspace.spaces[0].pinnedOrder, [.folder(a)])
        for invalid: [AvenSpace.PinnedItem] in [[.folder(a), .folder(a)], [.tab(UUID())], [.tab(ids[1])]] {
            workspace.spaces[0].pinnedOrder = invalid
            XCTAssertThrowsError(try workspace.validate())
        }
    }
}
