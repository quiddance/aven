import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPinGroupingTests: XCTestCase {
    func testManagerFolderRowsResolveAgainstSavedOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        var folder = AvenFolder(name: "Projects")
        folder.collapsed = true
        let next = AvenFolder(name: "Archive")
        let tabs = try (0...3).map { index in
            AvenTab(
                url: try XCTUnwrap(URL(string: "https://example.test/\(index)")),
                title: "Page \(index)", pinned: index != 3)
        }
        let space = workspace.selectedSpaceID
        let moving = tabs[3].id
        workspace.spaces[0].folders = [folder, next]
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].tabs[0].folderID = folder.id
        workspace.spaces[0].tabs[1].folderID = folder.id
        workspace.spaces[0].selectedTabID = moving
        workspace.spaces[0].pinnedOrder = [.folder(folder.id), .tab(tabs[2].id), .folder(next.id)]
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let original = owner.rawSnapshot
        func preview(_ placement: TabPlacement, before: UUID?) throws -> AvenSpace {
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .transfer, space: space, name: "", method: nil, target: space,
                moving: moving, placement: placement, before: before)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, original)
            return try XCTUnwrap(plan.updated.spaces.first)
        }
        let first = try preview(.folder(folder.id), before: folder.id)
        XCTAssertTrue(first.folders[0].collapsed)
        XCTAssertEqual(first.selectedTabID, moving)
        XCTAssertEqual(first.tabs.filter { $0.folderID == folder.id }.map(\.id), [moving, tabs[0].id, tabs[1].id])
        let middle = try preview(.folder(folder.id), before: tabs[1].id)
        XCTAssertEqual(middle.tabs.filter { $0.folderID == folder.id }.map(\.id), [tabs[0].id, moving, tabs[1].id])
        let root = try preview(.pins, before: next.id)
        XCTAssertEqual(root.pinnedItems, [.folder(folder.id), .tab(tabs[2].id), .tab(moving), .folder(next.id)])
        XCTAssertThrowsError(try preview(.pins, before: tabs[0].id))
        XCTAssertThrowsError(try preview(.pins, before: UUID()))
        XCTAssertThrowsError(try preview(.folder(folder.id), before: tabs[2].id))
        XCTAssertThrowsError(try preview(.folder(UUID()), before: folder.id))
        XCTAssertEqual(owner.rawSnapshot, original)
    }

    func testFolderEdgesAndPinEdgesUseTheSameRootOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        let first = AvenFolder(name: "One")
        let second = AvenFolder(name: "Two")
        let tabs = try (0...2).map { index in
            AvenTab(
                url: try XCTUnwrap(URL(string: "https://example.test/\(index)")),
                title: "Page \(index)", pinned: index != 2)
        }
        let space = workspace.selectedSpaceID
        let a = tabs[0].id
        let b = tabs[1].id
        let moving = tabs[2].id
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].folders = [first, second]
        workspace.spaces[0].selectedTabID = moving
        workspace.spaces[0].pinnedOrder = [.tab(a), .folder(first.id), .folder(second.id), .tab(b)]
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = try Data(contentsOf: file)
        func place(_ kind: Int32, _ item: UUID, _ anchor: UUID) throws {
            try owner.regularSidebarAction(
                in: nil, expectedSpace: space, kind: kind, item: item, anchor: anchor)
        }
        try place(264, moving, first.id)
        try place(265, moving, second.id)
        XCTAssertThrowsError(try place(8, moving, a))
        XCTAssertThrowsError(try place(9, moving, UUID()))
        XCTAssertEqual(try Data(contentsOf: file), before)
        try place(9, moving, first.id)
        let middle = try XCTUnwrap(owner.snapshot?.spaces.first)
        XCTAssertEqual(middle.pinnedItems, [.tab(a), .folder(first.id), .tab(moving), .folder(second.id), .tab(b)])
        let saved = try XCTUnwrap(middle.tabs.first { $0.id == moving })
        XCTAssertEqual(saved.pinnedURL, tabs[2].url)
        try place(8, moving, first.id)
        XCTAssertEqual(
            owner.snapshot?.spaces.first?.pinnedItems,
            [.tab(a), .tab(moving), .folder(first.id), .folder(second.id), .tab(b)])
        try place(5, b, moving)
        let final = try XCTUnwrap(owner.snapshot?.spaces.first)
        XCTAssertEqual(final.pinnedItems, [.tab(a), .tab(moving), .tab(b), .folder(first.id), .folder(second.id)])
        XCTAssertEqual(final.tabs.first { $0.id == moving }, saved)
        XCTAssertEqual(final.selectedTabID, moving)
        XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).spaces.first, final)
    }

    func testGroupOnLoosePinIsAtomicAndRetainsSelectionAndSavedPages() throws {
        for pinned in [true, false] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("Workspace.json")
            var workspace = Workspace()
            let tabs = try (0...3).map { index in
                AvenTab(
                    url: try XCTUnwrap(URL(string: "https://example.test/\(index)")),
                    title: "Page \(index)", pinned: index != 3 || pinned)
            }
            let space = workspace.selectedSpaceID
            workspace.spaces[0].tabs = tabs
            workspace.spaces[0].selectedTabID = tabs[3].id
            try JSONEncoder().encode(workspace).write(to: file)
            let owner = try DesktopWorkspace(path: file.path)
            let before = try Data(contentsOf: file)
            func place(_ kind: Int32, _ item: Int, _ target: Int) throws {
                try owner.regularSidebarAction(
                    in: nil, expectedSpace: space, kind: kind, item: tabs[item].id, anchor: tabs[target].id)
            }
            try place(263, 3, 1)
            XCTAssertThrowsError(try place(7, 1, 1))
            if !pinned { XCTAssertThrowsError(try place(7, 1, 3)) }
            XCTAssertEqual(try Data(contentsOf: file), before)
            try place(7, 3, 1)
            let updated = try XCTUnwrap(owner.snapshot?.spaces.first)
            let folder = try XCTUnwrap(updated.folders.first)
            XCTAssertEqual(folder.name, "New Folder")
            XCTAssertFalse(folder.collapsed)
            XCTAssertEqual(updated.pinnedItems, [.tab(tabs[0].id), .folder(folder.id), .tab(tabs[2].id)])
            XCTAssertEqual(updated.selectedTabID, tabs[3].id)
            let members = updated.tabs.filter { $0.folderID == folder.id }
            XCTAssertEqual(members.map(\.id), [tabs[1].id, tabs[3].id])
            XCTAssertEqual(members.compactMap(\.pinnedURL), [tabs[1].url, tabs[3].url])
            let saved = try Data(contentsOf: file)
            XCTAssertThrowsError(try place(7, 0, 1))
            XCTAssertEqual(try Data(contentsOf: file), saved)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: saved).spaces.first, updated)
        }
    }
}
