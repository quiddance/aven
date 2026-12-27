import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWorkspaceExportTests: XCTestCase {
    func testUnavailableWorkspaceAndSink() {
        XCTAssertNil(desktopWorkspaceExportCapture(nil))
        XCTAssertEqual(desktopWorkspaceExportWrite(nil, nil, nil), 0)
        desktopWorkspaceExportClose(nil)
    }

    private func exportedData(_ captured: UnsafeMutableRawPointer) -> Data {
        let output = NSMutableData()
        let result = desktopWorkspaceExportWrite(captured, Unmanaged.passUnretained(output).toOpaque()) {
            context, bytes, count in
            guard let context else { return 0 }
            Unmanaged<NSMutableData>.fromOpaque(context).takeUnretainedValue().append(bytes, length: Int(count))
            return 1
        }
        XCTAssertEqual(result, 1)
        return output as Data
    }

    func testDesktopBackupPreservesNestedPinOrderAndLiteralLabelsThroughRestore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        let root = AvenFolder(name: "Archive › Work")
        var branch = AvenFolder(name: "Docs")
        branch.parentID = root.id
        branch.collapsed = true
        var leaf = AvenFolder(name: "Docs")
        leaf.parentID = branch.id
        func pin(_ title: String, in folder: AvenFolder) throws -> AvenTab {
            let url = try XCTUnwrap(URL(string: "https://example.test/" + title))
            var tab = AvenTab(url: url, title: title, pinned: true)
            tab.folderID = folder.id
            return tab
        }
        let first = try pin("first", in: branch)
        let last = try pin("last", in: branch)
        let deep = try pin("deep", in: leaf)
        workspace.spaces[0].folders = [root, branch, leaf]
        workspace.spaces[0].tabs = [last, deep, first]
        workspace.spaces[0].selectedTabID = deep.id
        workspace.spaces[0].nestedOrder = [
            .folder(branch.id), .tab(first.id), .folder(leaf.id), .tab(last.id), .tab(deep.id),
        ]
        try JSONEncoder().encode(workspace).write(to: file)

        let owner = try DesktopWorkspace(path: file.path)
        let captured = try withExtendedLifetime(owner) {
            try XCTUnwrap(desktopWorkspaceExportCapture(Unmanaged.passUnretained(owner).toOpaque()))
        }
        defer { desktopWorkspaceExportClose(captured) }
        let backup = try WorkspaceRestorePolicy.decodeBackup(exportedData(captured))
        XCTAssertEqual(backup.spaces.first?.selectedTabID, deep.id)
        let restored = try WorkspaceRestorePolicy.prepare(backup)
        let space = try XCTUnwrap(restored.spaces.first)
        XCTAssertNil(space.selectedTabID)
        let tree = FolderTree(space)
        XCTAssertEqual(tree.path(to: leaf.id), [root, branch, leaf])
        XCTAssertEqual(tree.children[branch.id], [.tab(first.id), .folder(leaf.id), .tab(last.id)])
        XCTAssertEqual(tree.children[leaf.id], [.tab(deep.id)])
    }

    #if !os(Windows)
        func testSnapshotOutlivesOwnerAndOmitsProtectedData() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("Workspace.json")
            var state = Workspace()
            state.spaces[0].name = "Regular"
            let profile = AvenProfile(name: "omit-profile")
            let space = AvenSpace(name: "omit-space", profileID: profile.id)
            state.profiles.append(profile)
            state.spaces.append(space)
            XCTAssertTrue(state.setSpaceProtection(.password, space: space.id, profile: profile.id))
            state.selectedSpaceID = space.id
            let original = try JSONEncoder().encode(state)
            try original.write(to: file)
            let captured: UnsafeMutableRawPointer
            do {
                let owner = try DesktopWorkspace(path: file.path, supportsProtection: true)
                let workspace = Unmanaged.passUnretained(owner).toOpaque()
                owner.visiting = true
                XCTAssertNil(desktopWorkspaceExportCapture(workspace))
                owner.visiting = false
                captured = try XCTUnwrap(desktopWorkspaceExportCapture(workspace))
            }
            defer { desktopWorkspaceExportClose(captured) }
            XCTAssertEqual(desktopWorkspaceExportWrite(captured, nil, nil), 0)
            XCTAssertEqual(desktopWorkspaceExportWrite(captured, nil) { _, _, _ in 0 }, 0)
            let data = exportedData(captured)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("omit-"))
            let exported = try WorkspaceSnapshot.decode(data).workspace
            XCTAssertEqual(exported.spaces.map(\.name), ["Regular"])
            XCTAssertEqual(exported.profiles.map(\.id), [state.profiles[0].id])
            XCTAssertEqual(exported.selectedSpaceID, state.spaces[0].id)
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    #endif
}
