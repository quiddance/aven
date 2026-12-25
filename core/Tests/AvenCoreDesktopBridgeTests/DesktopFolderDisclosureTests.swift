import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopFolderDisclosureTests: XCTestCase {
    private final class Pages {
        var live = Set<String>()
        var projected = [String]()
        var queried = [String]()
    }

    func testCollapsedPinsAndKeyboardUseTheSameLiveSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        var folder = AvenFolder(name: "Projects")
        folder.collapsed = true
        workspace.spaces[0].folders = [folder]
        let tabs = try (0...3).map { index in
            let url = try XCTUnwrap(URL(string: "https://example.test/\(index)"))
            var tab = AvenTab(url: url, pinned: index != 3)
            if tab.pinned { tab.folderID = folder.id }
            return tab
        }
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].selectedTabID = tabs[3].id
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let original = try Data(contentsOf: file)
        let pages = Pages()
        defer { withExtendedLifetime((owner, pages)) {} }
        let handle = Unmanaged.passUnretained(owner).toOpaque()
        let context = Unmanaged.passUnretained(pages).toOpaque()
        let loaded: DesktopTabLoaded = { context, tab in
            guard let context else { return -1 }
            let pages = Unmanaged<Pages>.fromOpaque(context).takeUnretainedValue()
            let id = String(cString: tab)
            pages.queried.append(id)
            return pages.live.contains(id) ? 1 : 0
        }
        let visit: WorkspaceVisitor = { context, kind, id, _, _, _, _, _, _ in
            guard let context, kind == 7 else { return }  // AVEN_WORKSPACE_FOLDER_TAB
            Unmanaged<Pages>.fromOpaque(context).takeUnretainedValue().projected.append(String(cString: id))
        }
        let ids = tabs.map(\.id.uuidString)
        for visible in [[ids[0], ids[2]], [ids[2]], []] {
            pages.live = Set(visible + [ids[3], UUID().uuidString])
            pages.queried = []
            pages.projected = []
            visitWorkspaceSidebar(handle, nil, context, loaded, context, visit)
            XCTAssertEqual(pages.queried, Array(ids.prefix(3)))
            XCTAssertEqual(pages.projected, visible)
            pages.projected = []
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let status = visitOpenDesktopSpacesManager(
                handle, nil, context, { _, _, _, _, _, _, _, _, _ in },
                { context, kind, _, id, _, _, _, _, _, _, _, _, _, _ in
                    guard let context, kind == 7 else { return }
                    Unmanaged<Pages>.fromOpaque(context).takeUnretainedValue().projected.append(String(cString: id))
                }, { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &rows, context, loaded)
            XCTAssertEqual(status, WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(pages.projected, visible)
            let result = try XCTUnwrap(
                desktopSidebarShortcutIntent(handle, nil, "tab1", ids[3], 16, -1, context, loaded))
            defer { result.deallocate() }
            let data = Data(String(cString: result).utf8)
            let intent = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(intent["kind"] as? String, "selectTab")
            XCTAssertEqual(intent["id"] as? String, visible.first ?? ids[3])
        }
        pages.live = Set(ids)
        visitWorkspace(handle, context, visit)
        XCTAssertTrue(pages.projected.isEmpty)
        owner.visiting = true
        visitWorkspaceSidebar(handle, nil, context, loaded, context, visit)
        owner.visiting = false
        XCTAssertTrue(pages.projected.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testLoadedPinInExpandedChildUnderCollapsedParent() throws {
        var workspace = Workspace()
        var root = AvenFolder(name: "Work")
        root.collapsed = true
        var child = AvenFolder(name: "Docs")
        child.parentID = root.id
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")), pinned: true)
        tab.folderID = child.id
        workspace.spaces[0].folders = [root, child]
        workspace.spaces[0].tabs = [tab]
        let loaded: DesktopTabLoaded = { _, _ in 1 }
        let open = workspace.openFolderTabs(context: nil, loaded: loaded)
        XCTAssertEqual(open, [tab.id])
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: open), [tab.id])
    }

    func testPartialRowsExcludeSplitMembersAndRespectSectionCollapse() throws {
        var workspace = Workspace()
        var folder = AvenFolder(name: "Saved")
        folder.collapsed = true
        let address = try XCTUnwrap(URL(string: "https://example.test/"))
        var tabs = (0..<4).map { _ in AvenTab(url: address, pinned: true) }
        for i in tabs.indices { tabs[i].folderID = folder.id }
        let ids = tabs.map(\.id)
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].setSplit([ids[1], ids[2]], layout: .sideBySide)
        let loaded: DesktopTabLoaded = { _, _ in 1 }
        let open = workspace.openFolderTabs(context: nil, loaded: loaded)
        XCTAssertEqual(open, [ids[0], ids[3]])
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: open), [ids[0], ids[3], ids[1]])
        XCTAssertEqual(workspace.spaces[0].selectionOrder(openTabIDs: open), [ids[0], ids[3], ids[1], ids[2]])
        workspace.spaces[0].pinsCollapsed = true
        XCTAssertTrue(workspace.openFolderTabs(context: nil, loaded: loaded).isEmpty)
        XCTAssertEqual(workspace.spaces[0].sidebarTabIDs(openTabIDs: open), [ids[1]])
        let manager = workspace.spaces[0].openFolderTabs(context: nil, loaded: loaded)
        XCTAssertEqual(manager, open)
        XCTAssertEqual(
            workspace.spaces[0].selectionOrder(manager: true, openTabIDs: open), [ids[0], ids[3], ids[1], ids[2]])
        XCTAssertTrue(workspace.spaces[0].folders[0].collapsed)
        workspace.spaces[0].pinsCollapsed = false
        XCTAssertTrue(workspace.removeFolder(folder.id, inSpace: workspace.selectedSpaceID))
        XCTAssertTrue(workspace.spaces[0].tabs.allSatisfy { $0.pinned && $0.folderID == nil })
        XCTAssertEqual(workspace.spaces[0].tabs.map(\.id), ids)
    }
}
