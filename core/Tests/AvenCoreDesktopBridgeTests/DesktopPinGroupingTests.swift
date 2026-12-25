import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPinGroupingTests: XCTestCase {
    func testNestedFolderEdgesAndFirstPositionFollowSiblingOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        let root = AvenFolder(name: "Work")
        var child = AvenFolder(name: "Docs")
        child.parentID = root.id
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].folders = [root, child]
        workspace.spaces[0].tabs = [tab]
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        func place(_ kind: Int32, _ anchor: UUID) throws -> [AvenSpace.PinnedItem]? {
            try owner.regularSidebarAction(
                in: nil, expectedSpace: workspace.selectedSpaceID, kind: kind, item: tab.id, anchor: anchor)
            let space = try XCTUnwrap(owner.snapshot?.spaces.first)
            return FolderTree(space).children[root.id]
        }
        XCTAssertEqual(try place(6, root.id), [.tab(tab.id), .folder(child.id)])
        XCTAssertEqual(try place(9, child.id), [.folder(child.id), .tab(tab.id)])
        XCTAssertEqual(try place(8, child.id), [.tab(tab.id), .folder(child.id)])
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
        XCTAssertThrowsError(try place(8, first.id, second.id))
        XCTAssertThrowsError(try place(7, first.id, a))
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

    func testAppendingAnExistingPinAfterAManagedFolderDiffersFromPinMenu() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let profile = workspace.spaces[0].profileID
        let pin = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/pin")), pinned: true)
        workspace.spaces[0].tabs = [pin]
        workspace.spaces[0].selectedTabID = pin.id
        let folder = try XCTUnwrap(workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: space))
        workspace.spaces[0].pinnedOrder = [.tab(pin.id), .folder(folder)]
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = try Data(contentsOf: file)
        try owner.placeRegularTab(
            in: nil, expectedSpace: space, tab: pin.id, sourceProfile: profile, action: Action.pinTab.rawValue,
            folder: "", commit: true)
        func place(_ action: Int32) throws {
            try owner.regularSidebarAction(in: nil, expectedSpace: space, kind: action, item: pin.id, anchor: folder)
        }
        XCTAssertThrowsError(try place(262))
        try place(265)
        XCTAssertEqual(try Data(contentsOf: file), before)
        try place(9)
        let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.spaces[0].pinnedItems, [.folder(folder), .tab(pin.id)])
        XCTAssertEqual(saved.spaces[0].tabs, [pin])
    }

    func testLocalPagesCannotMoveIntoPinsThroughFolderEdgesOrPinMenu() throws {
        for address in ["file:///C:/fixture.html", "chrome://settings/"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("Workspace.json")
            var workspace = Workspace()
            let space = workspace.selectedSpaceID
            let folder = AvenFolder(name: "Reading")
            let tab = AvenTab(url: try XCTUnwrap(URL(string: address)))
            workspace.spaces[0].tabs = [tab]
            workspace.spaces[0].selectedTabID = tab.id
            workspace.spaces[0].folders = [folder]
            try JSONEncoder().encode(workspace).write(to: file)
            let owner = try DesktopWorkspace(path: file.path)
            let before = try Data(contentsOf: file)
            for kind: Int32 in [264, 265, 8, 9] {
                XCTAssertThrowsError(
                    try owner.regularSidebarAction(
                        in: nil, expectedSpace: space, kind: kind, item: tab.id, anchor: folder.id))
            }
            for commit in [false, true] {
                XCTAssertThrowsError(
                    try owner.placeRegularTab(
                        in: nil, expectedSpace: space, tab: tab.id, sourceProfile: workspace.spaces[0].profileID,
                        action: Action.pinTab.rawValue, folder: "", commit: commit))
            }
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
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
            var managed = workspace
            managed.spaces[0].tabs[3].liveItem = LiveFolderItem(key: "managed", url: tabs[3].url, title: "Managed")
            XCTAssertThrowsError(
                try owner.stagePinGroup(
                    in: managed, source: space, destination: space, moving: tabs[3].id, anchor: tabs[1].id,
                    name: "New Folder"))
            var pending = workspace
            pending.spaces[0].tabs[1].pendingWebNavigation = true
            XCTAssertThrowsError(
                try owner.stagePinGroup(
                    in: pending, source: space, destination: space, moving: tabs[3].id, anchor: tabs[1].id,
                    name: "New Folder"))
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
