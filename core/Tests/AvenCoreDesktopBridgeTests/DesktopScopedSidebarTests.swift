import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopScopedSidebarTests: XCTestCase {
    private func fixture(protected: Bool = false) throws -> (DesktopWorkspace, AvenSpace, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var folder = AvenFolder(name: "Reading")
        folder.collapsed = true
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        var pin = AvenTab(url: url, title: "Pin", pinned: true)
        pin.folderID = folder.id
        let first = AvenTab(url: url, title: "First")
        workspace.spaces[0].tabs = [pin, first, AvenTab(url: url, title: "Second")]
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].selectedTabID = first.id
        if protected {
            workspace.version = 2
            workspace.spaces[0].protection = .init(method: .password)
        } else {
            workspace.spaces.append(AvenSpace(name: "Other", profileID: workspace.profiles[0].id))
        }
        try JSONEncoder().encode(workspace).write(to: path)
        return (try DesktopWorkspace(path: path.path, supportsProtection: protected), workspace.spaces[0], path)
    }

    private func tabs(_ snapshot: SidebarSnapshot) -> [SidebarSnapshot.Tab] {
        snapshot.rows.compactMap { row in
            if case .tab(let tab, _) = row.content { return tab }
            return nil
        }
    }

    func testSameSpaceUsesWindowSelectionAndLoadedPinsWithoutWriting() throws {
        let (owner, space, path) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let ids = space.tabs.map(\.id)
        try owner.selectRegularWindow(id: child.id, action: Action.selectTab.rawValue, target: ids[2].uuidString)
        let primary = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: space.id)
        var secondary = DesktopSidebarState(windowID: child.id, spaceID: space.id)
        secondary.loadedTabIDs = [ids[0], UUID()]
        secondary.selection = TabSelection(spaceID: space.id, ids: [ids[1]])
        let before = try Data(contentsOf: path)
        let main = tabs(try XCTUnwrap(owner.sidebarSnapshot(in: owner.primaryWindowID, state: primary)))
        let other = tabs(try XCTUnwrap(owner.sidebarSnapshot(in: child.id, state: secondary)))
        XCTAssertEqual(main.map(\.id), Array(ids.dropFirst()))
        XCTAssertEqual(main.filter(\.isActive).map(\.id), [ids[1]])
        XCTAssertFalse(main.contains(where: \.isSelectedForOrganization))
        XCTAssertEqual(other.map(\.id), ids)
        XCTAssertEqual(other.filter(\.isActive).map(\.id), [ids[2]])
        XCTAssertEqual(other.filter(\.isSelectedForOrganization).map(\.id), [ids[1]])
        XCTAssertNil(owner.sidebarSnapshot(in: owner.primaryWindowID, state: secondary))
        XCTAssertNil(owner.sidebarSnapshot(in: child.id, state: primary))
        XCTAssertEqual(try Data(contentsOf: path), before)
    }

    func testChangedSpaceAndRetiredWindowCannotFallBackToPrimary() throws {
        let (owner, space, _) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let previous = DesktopSidebarState(windowID: child.id, spaceID: space.id)
        let other = try XCTUnwrap(owner.snapshot?.spaces.last)
        try owner.selectRegularWindow(id: child.id, action: Action.selectSpace.rawValue, target: other.id.uuidString)
        XCTAssertNil(owner.sidebarSnapshot(in: child.id, state: previous))
        let current = DesktopSidebarState(windowID: child.id, spaceID: other.id)
        let empty = try XCTUnwrap(owner.sidebarSnapshot(in: child.id, state: current))
        XCTAssertEqual(empty.rows.map(\.content), [.divider, .newTab])
        owner.closeRegularWindow(child.id)
        XCTAssertNil(owner.sidebarSnapshot(in: child.id, state: current))
        XCTAssertNil(owner.sidebarSnapshot(in: child.id, state: previous))
        let foreign = DesktopSidebarState(windowID: UUID(), spaceID: space.id)
        XCTAssertNil(owner.sidebarSnapshot(in: foreign.windowID, state: foreign))
    }

    func testReentrantAccessFailsAndDoesNotClearTheOuterVisit() throws {
        let (owner, space, _) = try fixture()
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: space.id)
        var visited = false
        owner.visitSnapshot { _ in
            visited = true
            XCTAssertNil(owner.sidebarSnapshot(in: state.windowID, state: state))
            XCTAssertTrue(owner.visiting)
        }
        XCTAssertTrue(visited)
        XCTAssertNotNil(owner.sidebarSnapshot(in: state.windowID, state: state))
    }

    // Windows requires SDK-backed profile admission, exercised separately in WindowsEncryptedStorageTests.
    #if !os(Windows)
        func testLockedSpaceNeverProjectsEvenWhenLoadedPinsAreSupplied() throws {
            let (owner, space, _) = try fixture(protected: true)
            try owner.enableProtection()
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let states = [owner.primaryWindowID, child.id].map {
                DesktopSidebarState(windowID: $0, spaceID: space.id, loadedTabIDs: [space.tabs[0].id])
            }
            for state in states {
                XCTAssertNil(owner.sidebarSnapshot(in: state.windowID, state: state))
            }
            let request = try owner.beginSpaceAuthentication(in: nil, space: space.id)
            try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            for state in states {
                let snapshot = try XCTUnwrap(owner.sidebarSnapshot(in: state.windowID, state: state))
                XCTAssertEqual(tabs(snapshot).map(\.id), space.tabs.map(\.id))
            }
            try owner.lockProtectedSpace(space.id)
            for state in states {
                XCTAssertNil(owner.sidebarSnapshot(in: state.windowID, state: state))
            }
            withExtendedLifetime(child) {}
        }
    #endif
}
