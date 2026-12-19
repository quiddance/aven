import AvenKit
import XCTest
@testable import AvenUI

final class TabDropLocationTests: XCTestCase {
    func testFolderEdgesChooseExactRootPositionsAndRetainedLastChildCanLeave() throws {
        var space = AvenSpace(name: "Test", profileID: UUID())
        var a = AvenFolder(name: "A")
        a.collapsed = true
        let b = AvenFolder(name: "B")
        var child = AvenTab(url: URL(string: "https://example.test/child")!, pinned: true)
        child.folderID = a.id
        space.folders = [a, b]; space.tabs = [child]
        let frame = CGRect(x: 8, y: 100, width: 300, height: 37)
        let header = TabDropTarget.folderHeader(a.id)
        let above = try XCTUnwrap(
            header.location(in: space, moving: child.id, at: CGPoint(x: 80, y: 102), frame: frame))
        XCTAssertEqual(above.placement, .pins)
        XCTAssertEqual(above.beforeFolder, a.id)
        let below = try XCTUnwrap(
            header.location(in: space, moving: child.id, at: CGPoint(x: 80, y: 136), frame: frame))
        XCTAssertEqual(below.placement, .pins)
        XCTAssertEqual(below.beforeFolder, b.id)
        let middle = try XCTUnwrap(
            header.location(in: space, moving: child.id, at: CGPoint(x: 80, y: frame.midY), frame: frame))
        XCTAssertEqual(middle.placement, .folder(a.id))
        space.folders[0].collapsed = false
        let childFrame = CGRect(x: 24, y: 140, width: 284, height: 37)
        let target = TabDropTarget.tab(child.id)
        let point = CGPoint(x: 80, y: childFrame.maxY + 6)
        XCTAssertTrue(target.hitFrame(childFrame, lastFolderPin: child.id).contains(point))
        let gap = try XCTUnwrap(
            target.location(in: space, moving: child.id, at: point, frame: childFrame, excluding: [child.id]))
        XCTAssertEqual(gap.placement, .pins)
        XCTAssertEqual(gap.beforeFolder, b.id)
        XCTAssertEqual(gap.line?.minX, frame.minX)
        for drop in [above, below, gap] {
            XCTAssertEqual(drop.line?.minX, frame.minX)
            XCTAssertEqual(drop.line?.maxX, frame.maxX)
        }
        XCTAssertNil(middle.line)
        XCTAssertTrue(header.showsHighlight(insertionFrame: middle.line))
        XCTAssertFalse(header.showsHighlight(insertionFrame: above.line))
        XCTAssertFalse(header.showsHighlight(insertionFrame: below.line))
        XCTAssertNil(
            target.location(in: space, moving: child.id, at: CGPoint(x: 80, y: childFrame.midY), frame: childFrame))
    }

    func testPartialFolderKeepsRootBoundaryBelowItsLastVisiblePin() throws {
        var space = AvenSpace(name: "Test", profileID: UUID())
        var folder = AvenFolder(name: "Folder")
        folder.collapsed = true
        let following = AvenFolder(name: "Following")
        space.folders = [folder, following]
        space.tabs = (0..<3).map { index in
            var tab = AvenTab(url: URL(string: "https://example.test/\(index)")!, pinned: true)
            tab.folderID = folder.id
            return tab
        }
        let open = space.tabs[1].id, moving = UUID()
        let headerFrame = CGRect(x: 8, y: 100, width: 300, height: 37)
        let header = try XCTUnwrap(
            TabDropTarget.folderHeader(folder.id).location(
                in: space, moving: moving, at: CGPoint(x: 80, y: 136), frame: headerFrame, openTabIDs: [open]))
        XCTAssertEqual(header.placement, .folder(folder.id))
        let frame = CGRect(x: 24, y: 140, width: 284, height: 37)
        let target = TabDropTarget.tab(open), point = CGPoint(x: 80, y: frame.maxY + 6)
        let last = TabDropTarget.lastFolderPin(in: space.tabs, collapsed: true, openTabIDs: [open])
        XCTAssertEqual(last, open)
        XCTAssertTrue(target.hitFrame(frame, lastFolderPin: last).contains(point))
        let expanded = TabDropTarget.lastFolderPin(in: space.tabs, collapsed: false, openTabIDs: [open])
        XCTAssertEqual(expanded, space.tabs.last?.id)
        XCTAssertFalse(target.hitFrame(frame, lastFolderPin: expanded).contains(point))
        XCTAssertNil(TabDropTarget.lastFolderPin(in: space.tabs, collapsed: true, openTabIDs: []))
        let below = try XCTUnwrap(
            target.location(
                in: space, moving: moving, at: point, frame: frame, openTabIDs: [open]))
        XCTAssertEqual(below.placement, .pins)
        XCTAssertEqual(below.beforeFolder, following.id)
        XCTAssertEqual(below.line?.minX, headerFrame.minX)
    }

    func testMovingFourthAfterFifthKeepsSixthAfterFourth() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            for index in 1...6 { store.navigate("https://example.com/\(index)") }
            let ids = store.space.tabs.map(\.id)
            let fifth = TabDropTarget.tab(ids[4])
            let visibleFrame = CGRect(x: 8, y: 200, width: 304, height: 37)
            let after = try XCTUnwrap(
                fifth.location(
                    in: store.space, moving: ids[3],
                    at: CGPoint(x: 80, y: 232), frame: visibleFrame))
            XCTAssertEqual(after.before, ids[5])
            XCTAssertTrue(store.placeTab(ids[3], in: after.placement, before: after.before))
            XCTAssertEqual(store.space.tabs.map(\.id), [ids[0], ids[1], ids[2], ids[4], ids[3], ids[5]])
            let before = try XCTUnwrap(
                fifth.location(
                    in: store.space, moving: ids[3],
                    at: CGPoint(x: 80, y: 201), frame: visibleFrame))
            XCTAssertTrue(store.placeTab(ids[3], in: before.placement, before: before.before))
            XCTAssertEqual(store.space.tabs.map(\.id), ids)
        }
    }

    func testRowHalvesChooseBeforeAndAfterWithoutCountingTheLiftedTab() throws {
        var space = AvenSpace(name: "Test", profileID: UUID())
        let tabs = (1...3).map { AvenTab(url: URL(string: "https://example.com/\($0)")!) }
        space.tabs = tabs
        let frame = CGRect(x: 8, y: 200, width: 300, height: 37)
        let target = TabDropTarget.tab(tabs[1].id)
        let before = try XCTUnwrap(
            target.location(in: space, moving: tabs[0].id, at: CGPoint(x: 80, y: 205), frame: frame))
        let after = try XCTUnwrap(
            target.location(in: space, moving: tabs[0].id, at: CGPoint(x: 80, y: 230), frame: frame))
        XCTAssertEqual(before.placement, .tabs)
        XCTAssertEqual(before.before, tabs[1].id)
        XCTAssertEqual(after.before, tabs[2].id)
        XCTAssertEqual(before.line?.midY, frame.minY - 1.5)
        XCTAssertEqual(after.line?.midY, frame.maxY + 1.5)
        let center = target.location(
            in: space, moving: tabs[0].id, at: CGPoint(x: 80, y: frame.midY), frame: frame, allowSplit: true)
        XCTAssertEqual(center?.split?.anchor, tabs[1].id)
        XCTAssertNil(center?.line)
        XCTAssertNil(target.location(in: space, moving: tabs[1].id, at: .zero, frame: frame))
        XCTAssertNil(TabDropTarget.area(.tabs).location(in: space, moving: tabs[0].id, at: .zero, frame: frame)?.line)
    }

    func testSidebarSplitUsesTheHorizontalSlotForEveryPaneCount() throws {
        var space = AvenSpace(name: "Test", profileID: UUID())
        space.tabs = (1...5).map { AvenTab(url: URL(string: "https://example.com/\($0)")!) }
        let ids = space.tabs.map(\.id)
        let frame = CGRect(x: 32, y: 200, width: 300, height: 37)
        let target = TabDropTarget.tab(ids[0])
        for (existingCount, layout) in [(1, SplitLayout.sideBySide), (2, .columns), (3, .grid)] {
            let existing = Array(ids.prefix(existingCount))
            let moving = ids[existingCount]
            let count = existingCount + 1
            if existingCount > 1 {
                space.splits = [
                    AvenSplit(
                        tabIDs: existing, layout: existingCount == 2 ? .stacked : .bottomRow, anchor: ids[0])
                ]
            }
            for slot in 0..<count {
                let x = frame.minX + frame.width * (CGFloat(slot) + 0.5) / CGFloat(count)
                let location = target.location(
                    in: space, moving: moving, at: CGPoint(x: x, y: frame.midY), frame: frame, allowSplit: true)
                var expected = existing
                expected.insert(moving, at: slot)
                XCTAssertEqual(location?.split, SidebarSplitDrop(anchor: ids[0], ids: expected, layout: layout))
                XCTAssertNil(location?.line)
            }
        }

        let center = CGPoint(x: frame.midX, y: frame.midY)
        XCTAssertNil(
            target.location(in: space, moving: ids[1], at: center, frame: frame, allowSplit: true)?.split)
        space.splits = [AvenSplit(tabIDs: Array(ids.prefix(4)), layout: .grid, anchor: ids[0])]
        XCTAssertNil(
            target.location(in: space, moving: ids[4], at: center, frame: frame, allowSplit: true)?.split)
    }

    func testFolderTitleHighlightsWhileItsBottomEdgeAndFirstChildShareTheIndentedLine() throws {
        var space = AvenSpace(name: "Test", profileID: UUID())
        let folder = AvenFolder(name: "Folder")
        let pin = AvenTab(url: URL(string: "https://example.com/pin")!, pinned: true)
        var child = AvenTab(url: URL(string: "https://example.com/child")!, pinned: true)
        child.folderID = folder.id
        space.tabs = [pin, child]; space.folders = [folder]
        let moving = UUID(), frame = CGRect(x: 8, y: 200, width: 300, height: 37)
        XCTAssertTrue(
            TabDropTarget.folderHeader(folder.id).hitFrame(frame).contains(
                CGPoint(x: 80, y: frame.maxY + 1)))
        let title = TabDropTarget.folderHeader(folder.id)
        let header = try XCTUnwrap(
            title.location(in: space, moving: moving, at: CGPoint(x: frame.midX, y: frame.midY), frame: frame))
        let bottom = try XCTUnwrap(
            title.location(in: space, moving: moving, at: CGPoint(x: frame.midX, y: frame.maxY), frame: frame))
        let childFrame = CGRect(x: frame.minX + 16, y: frame.minY, width: frame.width - 16, height: frame.height)
        let childLine = try XCTUnwrap(
            TabDropTarget.tab(child.id).location(
                in: space, moving: moving, at: CGPoint(x: 80, y: 230), frame: childFrame))
        let root = try XCTUnwrap(TabDropTarget.end(.pins).location(in: space, moving: moving, at: .zero, frame: frame))
        XCTAssertEqual(header.placement, .folder(folder.id))
        XCTAssertEqual(header.before, child.id)
        XCTAssertNil(header.line)
        XCTAssertTrue(title.showsHighlight(insertionFrame: header.line))
        XCTAssertFalse(title.showsHighlight(insertionFrame: bottom.line))
        XCTAssertEqual(bottom.placement, header.placement)
        XCTAssertEqual(bottom.before, child.id)
        XCTAssertEqual(bottom.line?.minX, frame.minX + 16)
        XCTAssertEqual(bottom.line?.width, try XCTUnwrap(root.line).width - 16)
        XCTAssertEqual(childLine.line?.minX, bottom.line?.minX)
        XCTAssertEqual(childLine.line?.width, bottom.line?.width)
        for drop in [root, bottom, childLine] {
            XCTAssertEqual(drop.line?.maxX, frame.maxX)
        }
        let target = TabDropTarget.tab(pin.id)
        XCTAssertEqual(
            target.location(in: space, moving: moving, at: CGPoint(x: 80, y: frame.midY), frame: frame)?.groupWith,
            pin.id)
        XCTAssertNil(
            target.location(in: space, moving: moving, at: CGPoint(x: 80, y: frame.minY), frame: frame)?.groupWith)
        XCTAssertNil(
            target.location(in: space, moving: moving, at: CGPoint(x: 80, y: frame.maxY), frame: frame)?.groupWith)
    }

    func testFolderChildBottomStaysInsideButTheGapBelowTargetsTheRoot() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/tab1")
            let first = try XCTUnwrap(store.selectedTab?.id)
            store.placeTab(first, in: .pins)
            store.addFolder(name: "folder1")
            let folder = store.space.folders[0].id
            store.navigate("https://example.com/tab2")
            let second = try XCTUnwrap(store.selectedTab?.id)
            store.placeTab(second, in: .folder(folder))
            let target = TabDropTarget.tab(second)
            let frame = CGRect(x: 24, y: 200, width: 284, height: 37)
            let below = CGPoint(x: 100, y: frame.maxY + 6)
            XCTAssertTrue(target.hitFrame(frame, lastFolderPin: second).contains(below))
            let drop = try XCTUnwrap(target.location(in: store.space, moving: first, at: below, frame: frame))
            XCTAssertEqual(drop.placement, .pins)
            XCTAssertEqual(drop.line?.minX, frame.minX - 16)
            XCTAssertNil(drop.before)
            let inside = try XCTUnwrap(
                target.location(in: store.space, moving: first, at: CGPoint(x: 100, y: frame.maxY - 1), frame: frame))
            XCTAssertEqual(inside.placement, .folder(folder))
            XCTAssertTrue(store.placeTab(first, in: inside.placement, before: inside.before))
            XCTAssertEqual(store.space.tabs.filter { $0.folderID == folder }.map(\.id), [second, first])
            XCTAssertEqual(store.tab(first)?.pinnedURL?.path, "/tab1")
            let reorder = try XCTUnwrap(
                target.location(in: store.space, moving: first, at: CGPoint(x: 100, y: frame.minY), frame: frame))
            XCTAssertTrue(store.placeTab(first, in: reorder.placement, before: reorder.before))
            XCTAssertEqual(store.space.tabs.filter { $0.folderID == folder }.map(\.id), [first, second])
        }
    }
}
