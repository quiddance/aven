import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWindowTransferTests: XCTestCase {
    func testPreviewTransferRequiresTheSameCollapsedFolderAndUnpinsOnlyOnCommit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var folder = AvenFolder(name: "Projects")
        folder.collapsed = true
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/draft")), title: "Draft", pinned: true)
        tab.folderID = folder.id
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let initial = try Data(contentsOf: path)
        func transfer(_ source: UUID?, commit: Bool) throws {
            try owner.transferWindowTab(
                from: nil, to: child, tab: tab.id, before: nil, commit: commit, fromFolder: source)
        }
        XCTAssertThrowsError(try transfer(nil, commit: true))
        XCTAssertThrowsError(try transfer(UUID(), commit: true))
        try transfer(folder.id, commit: false)
        XCTAssertEqual(try Data(contentsOf: path), initial)
        try transfer(folder.id, commit: true)
        let result = try XCTUnwrap(owner.regularWindowSnapshot(child.id)?.spaces.first)
        XCTAssertEqual(result.selectedTabID, tab.id)
        XCTAssertEqual(result.tabs.first?.id, tab.id)
        XCTAssertEqual(result.tabs.first?.pinned, false)
        XCTAssertNil(result.tabs.first?.folderID)
        XCTAssertEqual(result.folders.first?.collapsed, true)
        XCTAssertThrowsError(try transfer(folder.id, commit: true))
    }

    func testTransferPreservesIdentityAndProfileAndPreflightDoesNotSave() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/draft")), title: "Draft")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        workspace.profiles.append(AvenProfile(name: "Other Profile"))
        workspace.spaces.append(AvenSpace(name: "Destination", profileID: workspace.profiles[1].id))
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        try owner.selectRegularWindow(
            id: child.id, action: Action.selectSpace.rawValue,
            target: workspace.spaces[1].id.uuidString)
        let before = try Data(contentsOf: path)
        try owner.transferWindowTab(from: nil, to: child, tab: tab.id, before: nil, commit: false)
        XCTAssertEqual(try Data(contentsOf: path), before)
        try owner.transferWindowTab(from: nil, to: child, tab: tab.id, before: nil, commit: true)
        let moved = try XCTUnwrap(owner.rawSnapshot?.spaces[1].tabs.first)
        XCTAssertEqual(moved.id, tab.id)
        XCTAssertEqual(moved.profileID, workspace.spaces[0].profileID)
        XCTAssertEqual(moved.url, tab.url)
        XCTAssertTrue(try XCTUnwrap(owner.rawSnapshot).spaces[0].tabs.isEmpty)
        let committed = try Data(contentsOf: path)
        XCTAssertThrowsError(
            try owner.transferWindowTab(
                from: nil, to: child, tab: tab.id,
                before: nil, commit: true))
        XCTAssertEqual(try Data(contentsOf: path), committed)
        try owner.transferWindowTab(from: child, to: nil, tab: tab.id, before: nil, commit: true)
        XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.first?.id, tab.id)
    }

    func testSameSpaceRoundTripClearsSourceSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let first = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/first")), title: "First")
        let second = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/second")), title: "Second")
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = first.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        try owner.transferWindowTab(from: nil, to: child, tab: first.id, before: nil, commit: true)
        try owner.transferWindowTab(from: child, to: nil, tab: first.id, before: second.id, commit: false)
        try owner.transferWindowTab(from: child, to: nil, tab: first.id, before: second.id, commit: true)
        XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.map(\.id), [first.id, second.id])
        XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, first.id)
        XCTAssertNotEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID, first.id)
    }

    func testPinnedAndInvalidWindowTransfersLeaveStorageUntouched() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/pin")), title: "Pin")
        tab.pinned = true
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let before = try Data(contentsOf: path)
        for commit in [false, true] {
            XCTAssertThrowsError(
                try owner.transferWindowTab(from: nil, to: child, tab: tab.id, before: nil, commit: commit))
            XCTAssertThrowsError(
                try owner.transferWindowTab(from: nil, to: nil, tab: tab.id, before: nil, commit: commit))
            XCTAssertThrowsError(
                try owner.transferWindowTab(from: nil, to: child, tab: UUID(), before: nil, commit: commit))
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

}
