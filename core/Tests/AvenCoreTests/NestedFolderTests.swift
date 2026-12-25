import Foundation
import XCTest

@testable import AvenCore

final class NestedFolderTests: XCTestCase {
    private func add(_ name: String, to parent: UUID?, in workspace: inout Workspace) throws -> UUID {
        try XCTUnwrap(
            workspace.createFolder(name: name, parent: parent, inSpace: workspace.selectedSpaceID, isPrivate: false))
    }

    private func pin(_ title: String, in folder: UUID? = nil) throws -> AvenTab {
        var pin = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/" + title)), title: title, pinned: true)
        pin.folderID = folder
        return pin
    }

    func testDisclosureSearchSelectionAndBackupFollowIdentity() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let root = try add("Work", to: nil, in: &workspace)
        let middle = try add("Docs", to: root, in: &workspace)
        let leaf = try add("Docs", to: middle, in: &workspace)
        let other = try add("Docs", to: nil, in: &workspace)
        let first = try pin("one", in: leaf)
        let second = try pin("two", in: middle)
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = first.id
        XCTAssertTrue(workspace.toggleFolder(middle, inSpace: space))
        XCTAssertTrue(workspace.toggleFolder(root, inSpace: space))
        let rows = SidebarRows(space: workspace.spaces[0], manager: false, openTabIDs: [first.id])
        XCTAssertEqual(
            rows.pins, [.folder(root), .folder(middle), .folder(leaf), .tab(first.id), .folder(other), .pinsEnd])
        XCTAssertEqual(rows.depths[.tab(first.id)], 3)
        XCTAssertEqual(rows.partialFolders, [root, middle, leaf])
        XCTAssertFalse(workspace.spaces[0].folders[2].collapsed)
        XCTAssertEqual(rows.lastBranchPins, [first.id])
        XCTAssertEqual(workspace.spaces[0].selectionOrder(openTabIDs: [first.id]), [first.id])
        XCTAssertEqual(workspace.spaces[0].selectionOrder(includingHidden: true), [second.id, first.id])
        XCTAssertTrue(workspace.renameFolder(middle, name: "Research", inSpace: space))
        let saved = try WorkspaceSnapshot.export(workspace)
        workspace = try WorkspaceSnapshot.decode(saved).workspace
        let restored = workspace.spaces[0]
        XCTAssertEqual(restored.folderLabel(leaf), "Work › Research › Docs")
        XCTAssertEqual(restored.folderLabel(other), "Docs")
        XCTAssertTrue(restored.folders[0].collapsed)
        XCTAssertTrue(restored.folders[1].collapsed)
        XCTAssertEqual(CommandBarResult.openTabs(matching: "Research › Docs", in: restored, excluding: nil), [first])
        XCTAssertTrue(workspace.toggleFolder(leaf, inSpace: space))
        XCTAssertEqual(workspace.spaces[0].selectionOrder(), [second.id, first.id])
    }

    func testReparentAndDissolvePreserveMixedOrderAndChildren() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let root = try add("Root", to: nil, in: &workspace)
        let middle = try add("Middle", to: root, in: &workspace)
        let leaf = try add("Leaf", to: middle, in: &workspace)
        let last = try pin("last", in: root)
        let first = try pin("first", in: middle)
        let child = try pin("child", in: leaf)
        let moving = try pin("moving")
        workspace.spaces[0].tabs = [last, first, child, moving]
        workspace.spaces[0].nestedOrder = [.folder(middle), .tab(last.id), .tab(first.id), .folder(leaf)]
        let transfer = TabTransfer(
            tabID: moving.id, destinationID: space, placement: .folder(middle), before: nil,
            activate: false, beforeFolder: leaf)
        guard case .ready(let plan) = transfer.decide(in: workspace, isPrivate: false, hasLivePage: false) else {
            return XCTFail("Valid sibling target")
        }
        workspace = try XCTUnwrap(plan.applying(to: workspace, replacementID: UUID(), hasLivePage: false))
        XCTAssertTrue(workspace.removeFolder(middle, inSpace: space))
        workspace = try WorkspaceSnapshot.decode(WorkspaceSnapshot.export(workspace)).workspace
        XCTAssertEqual(
            FolderTree(workspace.spaces[0]).children[root],
            [.tab(first.id), .tab(moving.id), .folder(leaf), .tab(last.id)])
        XCTAssertEqual(workspace.spaces[0].folderLabel(leaf), "Root › Leaf")
        XCTAssertTrue(workspace.moveFolder(leaf, under: nil, inSpace: space, isPrivate: false))
        XCTAssertEqual(workspace.spaces[0].selectionOrder(), [first.id, moving.id, last.id, child.id])
        XCTAssertTrue(workspace.removeFolder(root, inSpace: space))
        XCTAssertEqual(
            workspace.spaces[0].pinnedItems, [.tab(first.id), .tab(moving.id), .tab(last.id), .folder(leaf)])
        XCTAssertEqual(workspace.spaces[0].tabs.first { $0.id == child.id }?.folderID, leaf)
        try workspace.validate()
    }

    func testKeyboardMovesGuardProviderPrivateAndCyclicDestinations() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let root = try add("Root", to: nil, in: &workspace)
        let branch = try add("Branch", to: nil, in: &workspace)
        let leaf = try add("Leaf", to: branch, in: &workspace)
        let live = try XCTUnwrap(workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: space))
        let before = workspace
        for parent in [branch, leaf, live, UUID()] {
            XCTAssertFalse(workspace.moveFolder(branch, under: parent, inSpace: space, isPrivate: false))
        }
        XCTAssertFalse(workspace.moveFolder(branch, under: root, inSpace: space, isPrivate: true))
        XCTAssertFalse(workspace.moveFolder(live, under: root, inSpace: space, isPrivate: false))
        XCTAssertNil(workspace.createFolder(name: "Folder", parent: live, inSpace: space, isPrivate: false))
        XCTAssertEqual(workspace, before)
        let move = try XCTUnwrap(workspace.spaces[0].folderIndentation(branch, indent: true))
        XCTAssertEqual(move.parent, root)
        XCTAssertTrue(workspace.toggleFolder(root, inSpace: space))
        XCTAssertTrue(workspace.moveFolder(branch, under: move.parent, inSpace: space, isPrivate: false))
        XCTAssertFalse(workspace.spaces[0].folders[0].collapsed)
        XCTAssertEqual(workspace.spaces[0].folderLabel(leaf), "Root › Branch › Leaf")
        let out = try XCTUnwrap(workspace.spaces[0].folderIndentation(branch, indent: false))
        XCTAssertNil(out.parent)
        XCTAssertTrue(workspace.moveFolder(branch, under: out.parent, inSpace: space, isPrivate: false))
        try workspace.validate()
    }

    func testPinKeyboardTargetsAndProtectedProfileReplacement() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let root = try add("Root", to: nil, in: &workspace)
        let leaf = try add("Leaf", to: root, in: &workspace)
        let inside = try pin("inside", in: root)
        let outside = try pin("outside")
        workspace.spaces[0].tabs = [inside, outside]
        workspace.spaces[0].pinnedOrder = [.folder(root), .tab(outside.id)]
        workspace.spaces[0].nestedOrder = [.folder(leaf), .tab(inside.id)]
        let original = workspace.spaces[0]
        XCTAssertEqual(original.pinIndentation(outside.id, indent: true)?.parent, root)
        XCTAssertEqual(original.pinIndentation(inside.id, indent: true)?.parent, leaf)
        XCTAssertNil(try XCTUnwrap(original.pinIndentation(inside.id, indent: false)).parent)
        let profile = AvenProfile(name: "Private")
        workspace.profiles.append(profile)
        let protection = SpaceProtectionSettings(method: .password, storageVersion: 2, portablePassword: true)
        let changes = try XCTUnwrap(workspace.prepareProtectedSpace(space, profile: profile.id, protection: protection))
        let newID = try XCTUnwrap(changes.first { $0.previous == inside.id }?.next)
        workspace.unsealedSpaces.insert(space)
        let payload = try ProtectedSpacePayload(workspace: workspace, space: space)
        let sealed = try workspace.sealingSpaces([space])
        XCTAssertNil(sealed.spaces[0].nestedOrder)
        let restored = try payload.restoring(in: sealed, verifiedMethod: .password)
        XCTAssertEqual(restored.spaces[0].nestedOrder, [.folder(leaf), .tab(newID)])
        XCTAssertEqual(restored.spaces[0].folderLabel(leaf), "Root › Leaf")
    }

    func testLargeOrderedBackupValidatesWithoutDroppingStaleReferences() throws {
        var workspace = Workspace()
        let root = try add("Root", to: nil, in: &workspace)
        let pins = try (0..<2000).map { try pin(String($0), in: root) }
        workspace.spaces[0].tabs = pins
        workspace.spaces[0].nestedOrder = pins.reversed().map { .tab($0.id) }
        let first = try add("New Folder", to: root, in: &workspace)
        let restored = try WorkspaceSnapshot.decode(WorkspaceSnapshot.export(workspace)).workspace
        XCTAssertEqual(FolderTree(restored.spaces[0]).children[root]?.first, .folder(first))
        XCTAssertEqual(restored.spaces[0].selectionOrder(), pins.reversed().map(\.id))
        workspace.spaces[0].nestedOrder = [.tab(UUID())]
        XCTAssertThrowsError(try WorkspaceSnapshot.decode(JSONEncoder().encode(workspace)))
    }

    func testSpaceExportKeepsEssentialsPinsFoldersAndSplitInVisualOrder() throws {
        var workspace = Workspace()
        let root = try add("Reference", to: nil, in: &workspace)
        let source = workspace.selectedSpaceID
        let copied = AvenSpace(name: "Destination", profileID: workspace.spaces[0].profileID)
        let inside = try pin("inside", in: root)
        let loose = try pin("loose")
        let split = try pin("split")
        var regular = try pin("regular")
        regular.pinned = false
        var favorite = try pin("favorite")
        favorite.essential = true
        workspace.spaces[0].tabs = [regular, inside, loose, split, favorite]
        workspace.spaces[0].pinnedOrder = [.tab(split.id), .folder(root), .tab(loose.id)]
        workspace.spaces[0].setSplit([split.id, regular.id], layout: .sideBySide)
        try workspace.validate()
        XCTAssertEqual(workspace.spaces[0].pinnedOrder?.first, .tab(split.id))
        XCTAssertFalse(workspace.spaces[0].pinnedItems.contains(.tab(split.id)))
        workspace.spaces.append(copied)
        XCTAssertTrue(workspace.exportSpace(source, toSpace: copied.id))
        let result = try WorkspaceSnapshot.decode(WorkspaceSnapshot.export(workspace)).workspace.spaces[1]
        let titles = result.selectionOrder(includingHidden: true).compactMap { id in
            result.tabs.first { $0.id == id }?.title
        }
        XCTAssertEqual(titles, ["favorite", "inside", "loose", "split", "regular"])
    }

    func testRemovingFolderWhilePinIsInSplitKeepsItsPlaceWhenSplitEnds() throws {
        var workspace = Workspace()
        let folder = try add("Folder", to: nil, in: &workspace)
        let first = try pin("first", in: folder)
        let second = try pin("second", in: folder)
        let last = try pin("last")
        var regular = try pin("regular")
        regular.pinned = false
        workspace.spaces[0].tabs = [regular, last, second, first]
        workspace.spaces[0].pinnedOrder = [.folder(folder), .tab(last.id)]
        workspace.spaces[0].nestedOrder = [.tab(first.id), .tab(second.id)]
        workspace.spaces[0].setSplit([first.id, regular.id], layout: .sideBySide)
        XCTAssertTrue(workspace.removeFolder(folder, inSpace: workspace.selectedSpaceID))
        XCTAssertEqual(workspace.spaces[0].pinnedItems, [.tab(second.id), .tab(last.id)])
        workspace = try WorkspaceSnapshot.decode(WorkspaceSnapshot.export(workspace)).workspace
        _ = workspace.spaces[0].removeSplitTab(first.id)
        XCTAssertEqual(workspace.spaces[0].pinnedItems, [.tab(first.id), .tab(second.id), .tab(last.id)])
    }

    func testLegacyLabelsAndMalformedTrees() throws {
        var workspace = Workspace()
        let root = try add("A › B", to: nil, in: &workspace)
        let data = try WorkspaceSnapshot.export(workspace)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("parentID"))
        workspace = try WorkspaceSnapshot.decode(data).workspace
        XCTAssertEqual(workspace.spaces[0].folders.map(\.name), ["A › B"])
        var last = root
        for _ in 1..<FolderTree.maximumLevels {
            last = try add("Child", to: last, in: &workspace)
        }
        try workspace.validate()
        let space = workspace.selectedSpaceID
        XCTAssertNil(workspace.createFolder(name: "Too deep", parent: last, inSpace: space, isPrivate: false))
        let extra = try add("Extra", to: nil, in: &workspace)
        XCTAssertFalse(workspace.moveFolder(extra, under: last, inSpace: space, isPrivate: false))
        workspace.spaces[0].folders[FolderTree.maximumLevels].parentID = last
        XCTAssertThrowsError(try workspace.validate())
        workspace.spaces[0].folders.removeLast()
        for invalid in [root, last, UUID()] {
            workspace.spaces[0].folders[0].parentID = invalid
            XCTAssertThrowsError(try WorkspaceSnapshot.decode(JSONEncoder().encode(workspace)))
        }
    }
}
