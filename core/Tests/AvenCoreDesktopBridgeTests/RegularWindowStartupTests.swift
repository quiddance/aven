import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class RegularWindowStartupTests: XCTestCase {
    private func savedWorkspace() throws -> Workspace {
        var workspace = Workspace()
        let personal = AvenTab(url: try XCTUnwrap(URL(string: "https://personal.test/")), pinned: true)
        let work = AvenTab(url: try XCTUnwrap(URL(string: "https://work.test/")))
        workspace.spaces[0].tabs = [personal]
        workspace.spaces[0].selectedTabID = personal.id
        let profile = AvenProfile(name: "Work")
        workspace.profiles.append(profile)
        var space = AvenSpace(name: "Work", profileID: profile.id)
        space.tabs = [work]
        space.selectedTabID = work.id
        workspace.spaces.append(space)
        workspace.primaryWindowHidden = true
        let frame = WindowPlacement(x: -900, y: 20, width: 880, height: 670)
        let peer = RegularWindowState(id: UUID(), placement: frame, workspace: workspace)
        workspace.selectedSpaceID = space.id
        let child = RegularWindowState(id: UUID(), placement: frame, workspace: workspace)
        workspace.regularWindowStates = [peer, child]
        return workspace
    }

    private func withSavedFile(_ data: Data, _ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("workspace.json")
        try data.write(to: file)
        try body(file)
    }

    func testRestoreOffClearsAllSelectionsOnlyAtStartupAndRetainsWorkspace() throws {
        var saved = try savedWorkspace()
        let tab = saved.spaces[1].tabs[0]
        saved.tabNavigation = [
            tab.id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://work.test/previous", tab.url.absoluteString], "selectedIndex": 1,
                ]))
        ]
        var preferences = BrowserPreferences()
        preferences.restoreSession = false
        saved.preferences = preferences
        let data = try JSONEncoder().encode(saved)
        try withSavedFile(data) { file in
            let owner = try DesktopWorkspace(path: file.path)
            let active = try XCTUnwrap(owner.snapshot)
            XCTAssertEqual(active.selectedSpaceID, saved.selectedSpaceID)
            XCTAssertTrue(active.spaces.allSatisfy { $0.selectedTabID == nil })
            XCTAssertNil(active.tabNavigation)
            XCTAssertEqual(active.spaces.map(\.tabs), saved.spaces.map(\.tabs))
            XCTAssertEqual(active.profiles, saved.profiles)
            XCTAssertEqual(active.regularWindowStates, saved.regularWindowStates)
            let record = try XCTUnwrap(saved.regularWindowStates?.first)
            XCTAssertThrowsError(try owner.restoreRegularWindow(record.id)) {
                XCTAssertEqual($0 as? WorkspaceStatus, .unsupported)
            }
            XCTAssertEqual(try Data(contentsOf: file), data)
            try owner.mutate { $0.spaces[1].selectedTabID = tab.id }
            XCTAssertEqual(owner.snapshot?.spaces[1].selectedTabID, tab.id)
        }
    }

    func testNewWindowHasNoSelectionAndPrivateWindowStaysOutOfLayout() throws {
        let saved = try savedWorkspace()
        try withSavedFile(JSONEncoder().encode(saved)) { file in
            let owner = try DesktopWorkspace(path: file.path)
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let initial = try XCTUnwrap(owner.regularWindowSnapshot(child.id))
            XCTAssertEqual(initial.selectedSpaceID, saved.selectedSpaceID)
            XCTAssertTrue(initial.spaces.allSatisfy { $0.selectedTabID == nil })
            let privateWindow = try owner.openPrivateWindow(from: child)
            let personal = try XCTUnwrap(saved.spaces[0].selectedTabID)
            try owner.mutate(in: child.id) { workspace in
                XCTAssertTrue(workspace.selectTab(personal, visitedAt: Date()))
            }
            try owner.saveRegularWindowLayout([(child, nil)], primaryFrame: nil, primaryHidden: true)
            XCTAssertEqual(privateWindow.parentProfileID, saved.spaces[1].profileID)
            let persisted = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(persisted.regularWindowStates?.map(\.id), [child.restorationID])
            XCTAssertEqual(persisted.regularWindowStates?.first?.spaceID, saved.spaces[0].id)
            XCTAssertEqual(persisted.regularWindowStates?.first?.selections, [saved.spaces[0].id: personal])
            XCTAssertEqual(persisted.selectedSpaceID, saved.selectedSpaceID)
        }
    }

    func testInvalidChildFrameKeepsBothWindowsAndIndependentSelections() throws {
        let saved = try savedWorkspace()
        let states = try XCTUnwrap(saved.regularWindowStates)
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        var records = try XCTUnwrap(json["regularWindowStates"] as? [[String: Any]])
        records[0]["frame"] = [[1, 2], [3]]
        json["regularWindowStates"] = records
        try withSavedFile(JSONSerialization.data(withJSONObject: json)) { file in
            let owner = try DesktopWorkspace(path: file.path)
            let loaded = try XCTUnwrap(owner.snapshot?.regularWindowStates)
            XCTAssertEqual(loaded.map(\.id), states.map(\.id))
            XCTAssertNil(loaded.first?.placement)
            XCTAssertEqual(loaded.last?.placement, states.last?.placement)
            let peer = try owner.restoreRegularWindow(states[0].id)
            let child = try owner.restoreRegularWindow(states[1].id)
            XCTAssertThrowsError(try owner.restoreRegularWindow(peer.restorationID))
            let peerSpace = try XCTUnwrap(owner.regularWindowSnapshot(peer.id))
            XCTAssertEqual(peerSpace.selectedSpaceID, saved.spaces[0].id)
            XCTAssertEqual(peerSpace.spaces[0].selectedTabID, saved.spaces[0].selectedTabID)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, saved.spaces[1].id)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, saved.selectedSpaceID)
            let work = try XCTUnwrap(saved.spaces[1].selectedTabID)
            let personal = try XCTUnwrap(saved.spaces[0].selectedTabID)
            func host(_ tab: UUID, primaryVisible: Bool, focused: Int) throws -> Int? {
                try owner.regularWindowPageHost(
                    tab: tab, windows: [peer, child], visible: [primaryVisible, true, true], focused: focused)
            }
            XCTAssertEqual(try host(personal, primaryVisible: false, focused: 2), 1)
            XCTAssertEqual(try host(work, primaryVisible: false, focused: 0), 2)
            XCTAssertEqual(try host(work, primaryVisible: true, focused: 0), 0)
            XCTAssertEqual(try host(work, primaryVisible: true, focused: 2), 2)
            try owner.saveRegularWindowLayout(
                [(peer, nil), (child, states[1].placement)], primaryFrame: nil, primaryHidden: true)
            let persisted = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(persisted.primaryWindowHidden, true)
            XCTAssertEqual(persisted.regularWindowStates?.map(\.selections), states.map(\.selections))
            XCTAssertEqual(persisted.regularWindowStates?.map(\.spaceID), states.map(\.spaceID))
        }
    }
}
