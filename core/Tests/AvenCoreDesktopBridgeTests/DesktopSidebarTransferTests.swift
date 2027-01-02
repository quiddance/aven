import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSidebarTransferTests: XCTestCase {
    private func fixtureData(_ name: String) throws -> Data {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: repo.appendingPathComponent("platforms/desktop/sidebar-ui/tests/fixtures/\(name)"))
    }

    func testEveryEncodedLayoutAndPaneCountMatchesRustFixture() throws {
        let layouts = try JSONDecoder().decode([String: Int].self, from: fixtureData("layouts-v1.json"))
        XCTAssertEqual(layouts.count, SplitLayout.allCases.count)
        for layout in SplitLayout.allCases {
            let encoded = try JSONEncoder().encode(layout)
            let key = try JSONDecoder().decode(String.self, from: encoded)
            XCTAssertEqual(layouts[key], layout.tileCount)
        }
    }

    func testOnlyVisibleUnmarkedOrdinaryFoldersReceivePlainEligibility() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let icons = ["📁", "📂", "folder", "⭐", "bookmark.fill"]
        let folders = icons.enumerated().map { index, icon in
            var folder = AvenFolder(name: "Group \(index)")
            folder.icon = icon
            folder.collapsed = index == 0
            return folder
        }
        var child = AvenFolder(name: "Hidden")
        child.parentID = folders[0].id
        workspace.spaces[0].folders = folders + [child]
        let live = try XCTUnwrap(workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: space))
        try JSONEncoder().encode(workspace).write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: space)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let shown = try XCTUnwrap(binding.present(state))
        func folderRows(_ bytes: Data) throws -> [IntegrationData] {
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? IntegrationData)
            let rows = try XCTUnwrap(frame["rows"] as? [IntegrationData])
            return rows.compactMap { $0["folder"] as? IntegrationData }
        }
        let rows = try folderRows(shown.bytes)
        XCTAssertEqual(rows.count, folders.count + 1)
        XCTAssertFalse(rows.contains { $0.id("id") == child.id })
        for (index, folder) in folders.enumerated() {
            let row = try XCTUnwrap(rows.first { $0.id("id") == folder.id })
            XCTAssertNil(row["icon"])
            if index < 3 {
                XCTAssertEqual(row["plain"] as? Bool, true)
            } else {
                XCTAssertNil(row["plain"])
            }
        }
        let service = try XCTUnwrap(rows.first { $0.id("id") == live })
        XCTAssertEqual(service["live"] as? Bool, true)
        XCTAssertNil(service["plain"])
        try owner.mutate { $0.spaces[0].folders[0].icon = "⭐" }
        XCTAssertFalse(binding.isCurrent(state, presentation: shown.token))
        let fresh = try XCTUnwrap(binding.present(state))
        let updated = try XCTUnwrap(folderRows(fresh.bytes).first { $0.id("id") == folders[0].id })
        XCTAssertNil(updated["plain"])
    }

    func testTransferMatchesRustFixtureAndClearsOnStaleScope() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let space = try SidebarFixture.fixture(profile: workspace.profiles[0].id)
        workspace.spaces = [space]
        workspace.selectedSpaceID = space.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let state = DesktopSidebarState(
            windowID: owner.primaryWindowID, spaceID: space.id,
            selection: TabSelection(spaceID: space.id, ids: try [SidebarFixture.id(6), SidebarFixture.id(8)]),
            loadedTabIDs: try [SidebarFixture.id(6)])
        let data = try XCTUnwrap(owner.sidebarTransfer(in: owner.primaryWindowID, state: state))
        let actual = try JSONSerialization.jsonObject(with: data)
        var expected = try XCTUnwrap(
            JSONSerialization.jsonObject(with: fixtureData("sidebar-v1.json")) as? [String: Any])
        expected["window"] = owner.primaryWindowID.uuidString
        // Keep array order and JSON types, independent of Foundation collection bridging.
        func canonical(_ value: Any) throws -> String {
            let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            return String(decoding: bytes, as: UTF8.self)
        }
        XCTAssertEqual(try canonical(actual), try canonical(expected))
        XCTAssertNil(owner.sidebarTransfer(in: UUID(), state: state))
        owner.visitSnapshot { _ in
            XCTAssertNil(owner.sidebarTransfer(in: owner.primaryWindowID, state: state))
        }
    }
}

enum SidebarFixture {
    static func id(_ number: Int) throws -> UUID {
        try XCTUnwrap(UUID(uuidString: String(format: "AAAAAAAA-BBBB-CCCC-DDDD-%012d", number)))
    }

    static func fixture(profile: UUID) throws -> AvenSpace {
        var space = AvenSpace(name: "Example", profileID: profile)
        space.id = try id(1)
        var root = AvenFolder(name: "Работа")
        root.id = try id(4)
        root.collapsed = true
        var child = AvenFolder(name: "東京")
        child.id = try id(5)
        child.parentID = root.id
        space.folders = [root, child]
        let url = try XCTUnwrap(URL(string: "https://example.test/private"))
        var mail = AvenTab(id: try id(2), url: url, title: "Mail", pinned: true)
        mail.essential = true
        var notes = AvenTab(id: try id(6), url: url, title: "📂 \"Notes\"", pinned: true)
        notes.folderID = child.id
        var hidden = AvenTab(id: try id(11), url: url, title: "Hidden", pinned: true)
        hidden.folderID = child.id
        space.tabs = [
            mail, AvenTab(id: try id(3), url: url, title: "Pinned", pinned: true), notes, hidden,
            AvenTab(id: try id(7), url: url, title: "Regular"),
            AvenTab(id: try id(8), url: url, title: "Left"),
            AvenTab(id: try id(9), url: url, title: "Right"),
        ]
        space.splits = [AvenSplit(id: try id(10), tabIDs: try [id(8), id(9)], layout: .sideBySide, anchor: try id(8))]
        space.selectedTabID = try id(9)
        return space
    }
}
