import AvenKit
import XCTest

@testable import AvenUI

final class NestedFolderDropTests: XCTestCase {
    func testLastVisibleNestedPinCanMoveUpBeforeTheNextBranch() throws {
        let root = AvenFolder(name: "Root")
        var leaf = AvenFolder(name: "Leaf")
        leaf.parentID = root.id
        leaf.collapsed = true
        var next = AvenFolder(name: "Next")
        next.parentID = root.id
        var space = AvenSpace(name: "Work", profileID: UUID())
        space.folders = [root, leaf, next]
        let address = try XCTUnwrap(URL(string: "https://example.test/"))
        var pin = AvenTab(url: address, pinned: true)
        pin.folderID = leaf.id
        var hidden = AvenTab(url: address, pinned: true)
        hidden.folderID = leaf.id
        space.tabs = [pin, hidden]
        let target = TabDropTarget.tab(pin.id)
        let frame = CGRect(x: 32, y: 70, width: 168, height: 37)
        let projection = SidebarRows(space: space, manager: true, openTabIDs: [pin.id])
        XCTAssertEqual(projection.lastBranchPins, [pin.id])
        let point = CGPoint(x: 55, y: frame.maxY + 6)
        XCTAssertTrue(target.hitFrame(frame, lastFolderPin: pin.id).contains(point))
        let result = target.location(in: space, moving: pin.id, at: point, frame: frame, openTabIDs: [pin.id])
        XCTAssertEqual(result?.placement, .folder(root.id))
        XCTAssertEqual(result?.beforeFolder, next.id)
        XCTAssertEqual(result?.line?.minX, 16)
    }

    @MainActor
    func testDragRequiresDropInOriginalWindowAndSpaceAndRechecksAncestry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.addFolder(name: "Projects")
        store.addFolder(name: "Notes")
        let space = store.space.id
        let root = store.space.folders[0].id
        let notes = store.space.folders[1].id
        let leaf = try XCTUnwrap(store.addSubfolder(to: notes, inSpace: space))
        let before = store.space
        let drag = FolderDrag(owner: store.folderDragOwner, space: space, folder: notes)
        let foreign = FolderDrag(owner: UUID(), space: space, folder: notes)
        XCTAssertFalse(foreign.apply(to: store, in: space, under: root))
        XCTAssertFalse(drag.apply(to: store, in: UUID(), under: root))
        XCTAssertFalse(drag.apply(to: store, in: space, under: leaf))
        XCTAssertEqual(store.space, before)
        XCTAssertTrue(drag.apply(to: store, in: space, under: root))
        XCTAssertEqual(store.space.folders.last?.parentID, notes)
        let frame = CGRect(x: 16, y: 40, width: 200, height: 30)
        let header = TabDropTarget.folderHeader(notes)
        let edge = header.location(in: store.space, moving: UUID(), at: CGPoint(x: 60, y: 41), frame: frame)
        XCTAssertEqual(edge?.placement, .folder(root))
        XCTAssertEqual(edge?.beforeFolder, notes)
        let center = header.location(in: store.space, moving: UUID(), at: CGPoint(x: 60, y: 55), frame: frame)
        XCTAssertEqual(center?.placement, .folder(notes))
        XCTAssertEqual(center?.beforeFolder, leaf)
        XCTAssertTrue(drag.apply(to: store, in: space, under: nil))
        XCTAssertNil(store.space.folders[1].parentID)
    }
}
