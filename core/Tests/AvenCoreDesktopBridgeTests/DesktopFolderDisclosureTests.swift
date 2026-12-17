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
}
