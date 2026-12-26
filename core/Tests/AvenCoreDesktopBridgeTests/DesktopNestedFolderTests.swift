import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopNestedFolderTests: XCTestCase {
    private final class Rows {
        var values: [(Int32, String, String, String, UInt32)] = []
    }

    private func withTree(_ test: (DesktopWorkspace, AvenSpace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        var space = workspace.spaces[0]
        var root = AvenFolder(name: "One › literal")
        root.collapsed = true
        var child = AvenFolder(name: "Docs")
        child.parentID = root.id
        let other = AvenFolder(name: "Other")
        var pin = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")), title: "Page", pinned: true)
        pin.folderID = child.id
        space.tabs = [pin]
        space.folders = [root, child, other]
        space.selectedTabID = pin.id
        workspace.spaces[0] = space
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        try test(owner, space, file)
    }

    func testOptionsAndBranchCommandsCheckRevisionsRejectCyclesAndPreserveSelection() throws {
        try withTree { owner, space, file in
            let root = space.folders[0].id
            let child = space.folders[1].id
            let other = space.folders[2].id
            let initial = owner.revision
            func edit(_ action: DesktopSpacesManagerOperation, _ row: UUID, target: UUID? = nil) throws -> UUID {
                try XCTUnwrap(
                    owner.applySpacesManager(
                        in: nil, revision: owner.revision, rows: owner.revision, operation: action,
                        space: space.id, row: row, target: target, text: ""))
            }
            let created = try edit(.createSubfolder, child)
            let tree = try XCTUnwrap(owner.snapshot?.spaces.first)
            XCTAssertEqual(FolderTree(tree).label(created), "One › literal › Docs › New Folder")
            XCTAssertEqual(FolderTree(tree).children[child]?.first, .folder(created))
            XCTAssertTrue(tree.folders.allSatisfy { !$0.collapsed })
            XCTAssertThrowsError(
                try owner.applySpacesManager(
                    in: nil, revision: initial, rows: initial, operation: .removeFolder,
                    space: space.id, row: root, target: nil, text: ""))
            let data = try Data(contentsOf: file)
            let revision = owner.revision
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let reply = try XCTUnwrap(
                applyDesktopSpacesManager(
                    handle, nil, revision, revision, 40, space.id.uuidString, root.uuidString, "", "", 0, nil, nil))
            defer { reply.deallocate() }
            let options = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(String(cString: reply).utf8)) as? [String: Any])
            let destinations = try XCTUnwrap(options["destinations"] as? [[String: String]])
            XCTAssertEqual(destinations, [["id": other.uuidString, "path": "Other"]])
            XCTAssertEqual(options["top"] as? Bool, false)
            XCTAssertEqual(options["create"] as? Bool, true)
            for invalid in [root, child, created, UUID()] {
                XCTAssertThrowsError(
                    try owner.applySpacesManager(
                        in: nil, revision: revision, rows: revision, operation: .moveFolder,
                        space: space.id, row: root, target: invalid, text: ""))
            }
            XCTAssertEqual(owner.revision, revision)
            XCTAssertEqual(try Data(contentsOf: file), data)
            _ = try edit(.moveFolder, child, target: other)
            _ = try edit(.outdentFolder, child)
            _ = try edit(.indentFolder, child)
            _ = try edit(.removeFolder, child)
            let restored = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            let saved = restored.spaces[0]
            XCTAssertEqual(saved.selectedTabID, space.selectedTabID)
            XCTAssertEqual(saved.tabs.first?.folderID, other)
            XCTAssertEqual(FolderTree(saved).children[other], [.folder(created), .tab(space.tabs[0].id)])
        }
    }

    func testPartialPathMatchesManagerPreviewAndSidebarAndPreservesLiteralLabels() throws {
        try withTree { owner, space, _ in
            let root = space.folders[0].id
            let child = space.folders[1].id
            let rows = Rows()
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let context = Unmanaged.passUnretained(rows).toOpaque()
            let visit: WorkspaceVisitor = { context, kind, id, parent, _, title, _, _, flags in
                guard let context, kind == 6 || kind == 7 else { return }
                Unmanaged<Rows>.fromOpaque(context).takeUnretainedValue().values.append(
                    (kind, String(cString: id), String(cString: parent), String(cString: title), flags))
            }
            visitWorkspaceSidebar(handle, nil, nil, { _, _ in 1 }, context, visit)
            XCTAssertEqual(rows.values.map { $0.3 }, ["One › literal", "One › literal › Docs", "Page", "Other"])
            let header = try XCTUnwrap(rows.values.dropFirst().first)
            XCTAssertEqual(header.2, root.uuidString)
            XCTAssertEqual(rows.values.dropFirst(2).first?.2, child.uuidString)
            XCTAssertEqual(header.4 & 2, 2)
            let sidebar = rows.values
            rows.values.removeAll()
            var revision: UInt64 = 0
            var generation: UInt64 = 0
            let status = visitOpenDesktopSpacesManager(
                handle, nil, context, { _, _, _, _, _, _, _, _, _ in },
                { context, kind, _, id, parent, _, title, _, _, _, _, flags, _, _ in
                    guard let context, kind == 6 || kind == 7 else { return }
                    Unmanaged<Rows>.fromOpaque(context).takeUnretainedValue().values.append(
                        (kind, String(cString: id), String(cString: parent), String(cString: title), flags))
                }, { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &generation, nil, { _, _ in 1 })
            XCTAssertEqual(status, WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(rows.values.map { $0.1 }, sidebar.map { $0.1 })
            XCTAssertEqual(rows.values.map { $0.3 }, sidebar.map { $0.3 })
            let manager = try XCTUnwrap(rows.values.dropFirst().first)
            XCTAssertEqual(manager.2, header.2)
            XCTAssertEqual(manager.4 & 2, 2)
            rows.values.removeAll()
            _ = try owner.visitFolder(
                in: nil, expectedSpace: space.id, expectedProfile: space.profileID, folder: root, context: context,
                visitor: { context, kind, id, parent, _, title, _, _, flags, _, _ in
                    guard let context else { return }
                    Unmanaged<Rows>.fromOpaque(context).takeUnretainedValue().values.append(
                        (kind, String(cString: id), String(cString: parent), String(cString: title), flags))
                })
            XCTAssertEqual(rows.values.last?.3, "One › literal › Docs › Page")
            try owner.regularSidebarAction(in: nil, expectedSpace: space.id, kind: 1, item: child, anchor: nil)
            let revealed = try XCTUnwrap(owner.snapshot?.spaces.first)
            XCTAssertTrue(revealed.folders.allSatisfy { !$0.collapsed })
            XCTAssertEqual(revealed.selectedTabID, space.selectedTabID)
        }
    }

    func testSplitHeaderAndAfterPinInsertBeforeChildFolder() throws {
        for placement: Int32 in [5, 6] {
            try withTree { owner, space, _ in
                let root = space.folders[0].id
                let child = space.folders[1].id
                let url = try XCTUnwrap(URL(string: "https://example.test/split"))
                let moving = AvenTab(url: url, title: "Pane")
                let survivor = AvenTab(url: url, title: "Survivor")
                var first = AvenTab(url: url, title: "First", pinned: true)
                first.folderID = root
                try owner.mutate { workspace in
                    var changed = space
                    changed.tabs += [moving, survivor]
                    if placement == 5 { changed.tabs.append(first) }
                    XCTAssertTrue(
                        changed.applySplit(
                            [survivor.id, moving.id], layout: .sideBySide, focus: moving.id, beside: nil))
                    changed.selectedTabID = moving.id
                    workspace.spaces[0] = changed
                }
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                for commit in [false, true] {
                    _ = try owner.dropRegularSplitTab(
                        in: nil, expectedSpace: space.id, selected: moving.id, moving: moving.id,
                        placement: placement, anchor: placement == 5 ? first.id : root, workspaceRevision: &revision,
                        rowsRevision: &rows, commit: commit)
                }
                let result = try XCTUnwrap(owner.snapshot?.spaces.first)
                let prefix: [AvenSpace.PinnedItem] = placement == 5 ? [.tab(first.id)] : []
                XCTAssertEqual(FolderTree(result).children[root], prefix + [.tab(moving.id), .folder(child)])
                XCTAssertEqual(result.selectedTabID, survivor.id)
            }
        }
    }

    func testManagerAndBatchAfterEdgesResolveHiddenSiblingInSavedOrder() throws {
        try withTree { owner, space, _ in
            let root = space.folders[0].id
            let child = space.folders[1].id
            let url = try XCTUnwrap(URL(string: "https://example.test/drop"))
            let moving = AvenTab(url: url, title: "Moving")
            let second = AvenTab(url: url, title: "Second")
            var sleeping = AvenFolder(name: "Hidden")
            sleeping.parentID = root
            try owner.mutate { workspace in
                workspace.spaces[0].folders.append(sleeping)
                workspace.spaces[0].tabs += [moving, second]
            }
            let source = try XCTUnwrap(owner.snapshot?.spaces.first)
            XCTAssertThrowsError(try source.desktopAnchor(child, in: .pins, excluding: [], after: true))
            let single = try owner.prepareSpaceChange(
                in: nil, operation: .checkTransfer, space: space.id, name: "", method: nil,
                target: space.id, moving: moving.id, placement: .folder(root), before: child,
                afterPinnedSibling: true)
            XCTAssertEqual(
                FolderTree(single.updated.spaces[0]).children[root],
                [.folder(child), .tab(moving.id), .folder(sleeping.id)])
            let batch = try DesktopSidebarBatch("\(moving.id),\(second.id)", in: source)
            let result = try batch.move(
                in: XCTUnwrap(owner.snapshot), to: source, placement: .folder(root),
                before: child, afterPinnedSibling: true)
            XCTAssertEqual(
                FolderTree(result.workspace.spaces[0]).children[root],
                [.folder(child), .tab(moving.id), .tab(second.id), .folder(sleeping.id)])
        }
    }

    func testKeyboardPinMoveAndNestedDropAnchors() throws {
        try withTree { owner, space, _ in
            let root = space.folders[0].id
            let child = space.folders[1].id
            let pin = space.tabs[0].id
            let anchor = try space.desktopAnchor(root, in: .folder(root), excluding: [pin])
            XCTAssertNil(anchor.tab)
            XCTAssertEqual(anchor.folder, child)
            XCTAssertThrowsError(try space.desktopAnchor(child, in: .pins, excluding: [pin]))
            for (action, parent) in [(41, root), (40, child)] {
                try owner.placeRegularTab(
                    in: nil, expectedSpace: space.id, tab: pin, sourceProfile: space.profileID,
                    action: Int32(action), folder: "", commit: true)
                XCTAssertEqual(owner.snapshot?.spaces.first?.tabs.first?.folderID, parent)
            }
        }
    }
}
