import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class SplitDropBridgeTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, Workspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        workspace.spaces[0].tabs = try (0..<5).map { index in
            AvenTab(url: try XCTUnwrap(URL(string: "https://split\(index).example.test/")), title: "Pane \(index)")
        }
        workspace.spaces[0].folders = [AvenFolder(name: "Work")]
        workspace.spaces[0].selectedTabID = workspace.spaces[0].tabs[0].id
        try JSONEncoder().encode(workspace).write(to: file)
        try body(DesktopWorkspace(path: file.path), workspace, file)
    }

    func testInactiveGridCloseIsOneSaveAndArchivesOnlyItsMembersInOrder() throws {
        for refuse in [false, true] {
            try withWorkspace { owner, original, file in
                let space = original.spaces[0]
                let ids = space.tabs.map(\.id)
                let order = [ids[2], ids[1], ids[4], ids[3]]
                try owner.mutate { workspace in
                    XCTAssertTrue(workspace.spaces[0].applySplit(order, layout: .grid, focus: ids[2], beside: nil))
                    workspace.spaces[0].selectedTabID = ids[0]
                }
                let before = try XCTUnwrap(owner.rawSnapshot)
                let grid = try XCTUnwrap(before.spaces[0].splits.first)
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                func close(_ commit: Bool) throws -> UUID? {
                    try owner.splitRegularWindow(
                        in: nil, expectedSpace: space.id, selected: ids[0], target: grid.id, operation: .closeGroup,
                        layout: "", workspaceRevision: &revision, rowsRevision: &rows, commit: commit)
                }
                XCTAssertNil(try close(false))
                XCTAssertEqual(owner.rawSnapshot, before)
                let previous = revision
                if refuse {
                    try FileManager.default.removeItem(at: file)
                    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
                    XCTAssertThrowsError(try close(true))
                    XCTAssertEqual(owner.rawSnapshot, before)
                    XCTAssertEqual(owner.revision, previous)
                } else {
                    XCTAssertEqual(try close(true), ids[0])
                    XCTAssertEqual(owner.revision, previous + 1)
                    let result = try XCTUnwrap(owner.rawSnapshot)
                    XCTAssertTrue(result.spaces[0].splits.isEmpty)
                    XCTAssertEqual(result.spaces[0].tabs.map(\.id), [ids[0]])
                    XCTAssertEqual(result.archivedTabs?.map(\.tab.id), order)
                    XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)), result)
                    XCTAssertThrowsError(try close(true))
                }
            }
        }
    }

    func testDuplicateInactivePaneHonorsProfileAndUnsplitKeepsEveryTab() throws {
        try withWorkspace { owner, original, _ in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            var other = original.profiles[0]
            other.id = UUID()
            try owner.mutate { workspace in
                workspace.profiles.append(other)
                workspace.spaces[0].tabs[2].profileID = other.id
                XCTAssertTrue(
                    workspace.spaces[0].applySplit(Array(ids.dropFirst()), layout: .grid, focus: ids[1], beside: nil))
                workspace.spaces[0].selectedTabID = ids[0]
            }
            let before = try XCTUnwrap(owner.rawSnapshot?.spaces[0])
            let group = try XCTUnwrap(before.splits.first)
            let source = try owner.duplicateTab(
                in: nil, expectedSpace: space.id, tab: ids[2], expectedURL: nil, expectedProfile: nil, commit: false)
            XCTAssertEqual(source.profile, other.id)
            XCTAssertThrowsError(
                try owner.duplicateTab(
                    in: nil, expectedSpace: space.id, tab: ids[2], expectedURL: source.value,
                    expectedProfile: space.profileID, commit: true))
            XCTAssertEqual(owner.rawSnapshot?.spaces[0], before)
            let copied = try owner.duplicateTab(
                in: nil, expectedSpace: space.id, tab: ids[2], expectedURL: source.value,
                expectedProfile: source.profile, commit: true)
            let id = try XCTUnwrap(UUID(uuidString: copied.value))
            let duplicate = try XCTUnwrap(owner.rawSnapshot?.spaces[0])
            XCTAssertEqual(duplicate.splits, [group])
            XCTAssertEqual(duplicate.selectedTabID, id)
            let copy = try XCTUnwrap(duplicate.tabs.first { $0.id == id })
            XCTAssertEqual(copy.profileID, other.id)
            var expected = before.tabs
            let anchor = try XCTUnwrap(expected.firstIndex { $0.id == group.anchor })
            expected[anchor].connectionID = try XCTUnwrap(copy.connectionID)
            XCTAssertEqual(duplicate.tabs.filter { $0.id != id }, expected)
            XCTAssertEqual(duplicate.sidebarTabRows.map(\.id), [ids[0], group.anchor, id])
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            for commit in [false, true] {
                _ = try owner.splitRegularWindow(
                    in: nil, expectedSpace: space.id, selected: id, target: group.id, operation: .dissolve,
                    layout: "", workspaceRevision: &revision, rowsRevision: &rows, commit: commit)
            }
            let after = try XCTUnwrap(owner.rawSnapshot?.spaces[0])
            XCTAssertEqual(after.tabs, duplicate.tabs)
            XCTAssertEqual(after.selectedTabID, id)
            XCTAssertTrue(after.splits.isEmpty)
            XCTAssertTrue(owner.rawSnapshot?.archivedTabs?.isEmpty ?? true)
        }
    }

    func testOutboundPlacementIsPureAndAtomicWithSurvivorSelection() throws {
        for placement: Int32 in [0, 1, 2, 3, 4, 5, 6] {
            try withWorkspace { owner, original, file in
                let space = original.spaces[0]
                let ids = space.tabs.map(\.id)
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                _ = try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
                _ = try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: true)
                let grouped = try XCTUnwrap(owner.rawSnapshot)
                let bytes = try Data(contentsOf: file)
                let destination =
                    placement == 2 || placement == 6
                    ? space.folders[0].id
                    : placement == 4 || placement == 5 ? ids[3] : nil
                XCTAssertNil(
                    try owner.dropRegularSplitTab(
                        in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: placement,
                        anchor: destination, workspaceRevision: &revision, rowsRevision: &rows, commit: false))
                XCTAssertEqual(owner.rawSnapshot, grouped)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
                let preparedRevision = revision
                XCTAssertEqual(
                    try owner.dropRegularSplitTab(
                        in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: placement,
                        anchor: destination, workspaceRevision: &revision, rowsRevision: &rows, commit: true), ids[0])
                let result = try XCTUnwrap(owner.rawSnapshot)
                let moving = try XCTUnwrap(result.spaces[0].tabs.first { $0.id == ids[1] })
                XCTAssertEqual(owner.revision, preparedRevision + 1)
                XCTAssertNil(result.spaces[0].split(containing: ids[1]))
                XCTAssertEqual(result.spaces[0].selectedTabID, ids[0])
                XCTAssertEqual(Set(result.spaces[0].tabs.map(\.id)), Set(ids))
                XCTAssertEqual(moving.pinned, placement == 0 || placement == 1 || placement == 2 || placement == 6)
                XCTAssertEqual(moving.isEssential, placement == 1)
                XCTAssertEqual(moving.folderID, placement == 2 || placement == 6 ? destination : nil)
                if placement == 4 || placement == 5 {
                    let ordered = result.spaces[0].tabs.map(\.id)
                    let source = try XCTUnwrap(ordered.firstIndex(of: ids[1]))
                    let target = try XCTUnwrap(ordered.firstIndex(of: ids[3]))
                    XCTAssertEqual(source, target + (placement == 4 ? -1 : 1))
                }
                XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)), result)
            }
        }
    }

    func testOutboundSplitRowPlacementPreservesBothGroupsUntilOneCommit() throws {
        for placement: Int32 in [4, 5] {
            try withWorkspace { owner, original, file in
                let space = original.spaces[0]
                let ids = space.tabs.map(\.id)
                try owner.mutate(in: owner.primaryWindowID) { workspace in
                    _ = workspace.spaces[0].applySplit(
                        [ids[0], ids[1]], layout: .sideBySide, focus: ids[1], beside: nil)
                    _ = workspace.spaces[0].applySplit([ids[2], ids[3]], layout: .stacked, focus: ids[2], beside: nil)
                    workspace.spaces[0].selectedTabID = ids[1]
                }
                let before = try XCTUnwrap(owner.rawSnapshot)
                let bytes = try Data(contentsOf: file)
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                for (operation, anchor) in [(Int32(4), UUID()), (0, ids[3]), (7, ids[2])] {
                    XCTAssertThrowsError(
                        try owner.dropRegularSplitTab(
                            in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: operation,
                            anchor: anchor, workspaceRevision: &revision, rowsRevision: &rows, commit: false))
                    XCTAssertEqual(owner.rawSnapshot, before)
                    XCTAssertEqual(try Data(contentsOf: file), bytes)
                }
                _ = try owner.dropRegularSplitTab(
                    in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: placement,
                    anchor: ids[2], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
                XCTAssertEqual(
                    try owner.dropRegularSplitTab(
                        in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: placement,
                        anchor: ids[2], workspaceRevision: &revision, rowsRevision: &rows, commit: true), ids[0])
                let result = try XCTUnwrap(owner.rawSnapshot)
                XCTAssertNil(result.spaces[0].split(containing: ids[1]))
                XCTAssertEqual(result.spaces[0].split(containing: ids[2]), before.spaces[0].split(containing: ids[2]))
                let rowOrder = result.spaces[0].sidebarTabRows.map(\.id)
                let moving = try XCTUnwrap(rowOrder.firstIndex(of: ids[1]))
                let target = try XCTUnwrap(rowOrder.firstIndex(of: ids[2]))
                XCTAssertEqual(moving, target + (placement == 4 ? -1 : 1))
                XCTAssertEqual(Set(result.spaces[0].tabs.map(\.id)), Set(ids))
            }
        }
    }

    func testOutboundSaveFailureRetainsBothGroupAndPlacement() throws {
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            try owner.mutate(in: owner.primaryWindowID) { workspace in
                _ = workspace.spaces[0].applySplit([ids[0], ids[1]], layout: .sideBySide, focus: ids[1], beside: nil)
                workspace.spaces[0].selectedTabID = ids[1]
            }
            let grouped = owner.rawSnapshot
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            _ = try owner.dropRegularSplitTab(
                in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: 1,
                anchor: nil, workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertThrowsError(
                try owner.dropRegularSplitTab(
                    in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[1], placement: 1,
                    anchor: nil, workspaceRevision: &revision, rowsRevision: &rows, commit: true))
            XCTAssertEqual(owner.rawSnapshot, grouped)
        }
    }

    func testPreviewIsPureAndOrderedDropCommitsOneCompleteGroupWithoutCopies() throws {
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            let bytes = try Data(contentsOf: file)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            XCTAssertNil(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .stacked,
                    order: [ids[1], ids[0]], workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .stacked,
                    order: [ids[1], ids[0]], workspaceRevision: &revision, rowsRevision: &rows, commit: true), ids[1])
            let grouped = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(grouped.spaces[0].activeSplit?.tabIDs, [ids[1], ids[0]])
            XCTAssertEqual(grouped.spaces[0].activeSplit?.layout, .stacked)
            XCTAssertEqual(grouped.spaces[0].selectedTabID, ids[1])
            XCTAssertEqual(grouped.spaces[0].tabs.map(\.id), ids)
            XCTAssertEqual(grouped.spaces[0].tabs.map(\.url), space.tabs.map(\.url))
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)), grouped)

            XCTAssertNil(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[0], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertEqual(owner.rawSnapshot, grouped)
            _ = try owner.dropRegularWindowSplit(
                in: nil, expectedSpace: space.id, selected: ids[1], moving: ids[0], layout: .sideBySide,
                order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].activeSplit?.tabIDs, [ids[0], ids[1]])
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.map(\.id), ids)
        }
    }

    func testDropRefusesWrongMembershipDuplicateStaleSelectionAndOtherGroup() throws {
        try withWorkspace { owner, original, _ in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            for order in [[ids[1], ids[1]], [ids[1], ids[2]]] {
                XCTAssertThrowsError(
                    try owner.dropRegularWindowSplit(
                        in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .sideBySide,
                        order: order, workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            }
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: UUID(), selected: ids[0], moving: ids[1], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[2], moving: ids[1], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: UUID(), expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertEqual(owner.rawSnapshot, original)
            _ = try owner.mutate { workspace in
                XCTAssertTrue(
                    workspace.spaces[0].applySplit([ids[3], ids[4]], layout: .stacked, focus: ids[3], beside: nil))
            }
            let withOtherGroup = owner.rawSnapshot
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[3], layout: .sideBySide,
                    order: [ids[0], ids[3]], workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertEqual(owner.rawSnapshot, withOtherGroup)
            _ = try owner.dropRegularWindowSplit(
                in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .sideBySide,
                order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            _ = try owner.mutate { $0.spaces[0].name = "Changed while dragging" }
            let changed = owner.rawSnapshot
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[1], layout: .sideBySide,
                    order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: true))
            XCTAssertEqual(owner.rawSnapshot, changed)
        }
    }

    func testSaveRefusalRetainsWholePriorModelAndCABIRejectsOutOfRangeCount() throws {
        try withWorkspace { owner, original, file in
            let ids = original.spaces[0].tabs.map(\.id)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            _ = try owner.dropRegularWindowSplit(
                in: nil, expectedSpace: original.selectedSpaceID, selected: ids[0], moving: ids[1], layout: .sideBySide,
                order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            let backup = file.appendingPathExtension("before")
            try FileManager.default.moveItem(at: file, to: backup)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            defer {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.moveItem(at: backup, to: file)
            }
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: original.selectedSpaceID, selected: ids[0], moving: ids[1],
                    layout: .sideBySide, order: [ids[0], ids[1]], workspaceRevision: &revision, rowsRevision: &rows,
                    commit: true))
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: backup)), original)
            var status: Int32 = 0
            XCTAssertNil(
                dropDesktopWorkspaceSplitInWindow(
                    Unmanaged.passUnretained(owner).toOpaque(), nil, 0, nil, nil, nil, nil, nil, 5,
                    &revision, &rows, &status, nil))
            XCTAssertEqual(status, WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(owner.rawSnapshot, original)
        }
    }

    func testIncomingPaneBuildsFourTilesThenRefusesFifthWithoutChangingTheGroup() throws {
        try withWorkspace { owner, original, _ in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            var selected = ids[0]
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let plans: [(UUID, SplitLayout, [UUID])] = [
                (ids[1], .sideBySide, [ids[1], ids[0]]),
                (ids[2], .columns, [ids[1], ids[2], ids[0]]),
                (ids[3], .grid, [ids[3], ids[2], ids[0], ids[1]]),
            ]
            for (moving, layout, order) in plans {
                let before = owner.rawSnapshot
                _ = try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: selected, moving: moving, layout: layout, order: order,
                    workspaceRevision: &revision, rowsRevision: &rows, commit: false)
                XCTAssertEqual(owner.rawSnapshot, before)
                _ = try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: selected, moving: moving, layout: layout, order: order,
                    workspaceRevision: &revision, rowsRevision: &rows, commit: true)
                selected = moving
                XCTAssertEqual(owner.rawSnapshot?.spaces[0].activeSplit?.tabIDs, order)
                XCTAssertEqual(owner.rawSnapshot?.spaces[0].selectedTabID, moving)
            }
            let full = owner.rawSnapshot
            XCTAssertThrowsError(
                try owner.dropRegularWindowSplit(
                    in: nil, expectedSpace: space.id, selected: selected, moving: ids[4], layout: .grid, order: ids,
                    workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertEqual(owner.rawSnapshot, full)
            let reordered = [ids[3], ids[1], ids[0], ids[2]]
            _ = try owner.dropRegularWindowSplit(
                in: nil, expectedSpace: space.id, selected: selected, moving: ids[2], layout: .grid, order: reordered,
                workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            _ = try owner.dropRegularWindowSplit(
                in: nil, expectedSpace: space.id, selected: selected, moving: ids[2], layout: .grid, order: reordered,
                workspaceRevision: &revision, rowsRevision: &rows, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].activeSplit?.tabIDs, reordered)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.map(\.id), ids)
        }
    }

    func testRegisteredChildDropPreservesPrimarySelectionAndVisiblePage() throws {
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 3, target: ids[3].uuidString)
            let primary = try XCTUnwrap(owner.commandSnapshot(in: nil))
            let childBefore = try XCTUnwrap(owner.regularWindowSnapshot(child.id))
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            _ = try owner.dropRegularWindowSplit(
                in: child.id, expectedSpace: space.id, selected: ids[3], moving: ids[4], layout: .stacked,
                order: [ids[4], ids[3]], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            XCTAssertEqual(owner.commandSnapshot(in: nil), primary)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id), childBefore)
            _ = try owner.dropRegularWindowSplit(
                in: child.id, expectedSpace: space.id, selected: ids[3], moving: ids[4], layout: .stacked,
                order: [ids[4], ids[3]], workspaceRevision: &revision, rowsRevision: &rows, commit: true)
            let childAfter = try XCTUnwrap(owner.regularWindowSnapshot(child.id))
            XCTAssertEqual(childAfter.spaces[0].activeSplit?.tabIDs, [ids[4], ids[3]])
            XCTAssertEqual(childAfter.spaces[0].selectedTabID, ids[4])
            XCTAssertEqual(owner.commandSnapshot(in: nil)?.spaces[0].selectedTabID, primary.spaces[0].selectedTabID)
            XCTAssertEqual(owner.commandSnapshot(in: nil)?.spaces[0].visibleTabIDs, primary.spaces[0].visibleTabIDs)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(saved.spaces[0].selectedTabID, primary.spaces[0].selectedTabID)
            XCTAssertEqual(saved.spaces[0].tabs.map(\.id), ids)
        }
    }

    func testSidebarJoinPreviewsAndInsertsAtEveryPositionOfInactiveTargets() throws {
        for count in 1...3 {
            for position in 0...count {
                try withWorkspace { owner, original, file in
                    let space = original.spaces[0]
                    let ids = space.tabs.map(\.id)
                    let targets = Array(ids[1...count])
                    if count > 1 {
                        try owner.mutate(in: owner.primaryWindowID) { workspace in
                            _ = workspace.spaces[0].applySplit(
                                targets, layout: .automatic(tileCount: count), focus: targets[0], beside: targets[0])
                        }
                    }
                    let before = try XCTUnwrap(owner.rawSnapshot)
                    let oldGroup = before.spaces[0].split(containing: targets[0])
                    let bytes = try Data(contentsOf: file)
                    var revision: UInt64 = 0
                    var rows: UInt64 = 0
                    XCTAssertNil(
                        try owner.dropRegularSplitTab(
                            in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4],
                            placement: Int32(7 + position), anchor: targets[0],
                            workspaceRevision: &revision, rowsRevision: &rows, commit: false))
                    XCTAssertEqual(owner.rawSnapshot, before)
                    XCTAssertEqual(try Data(contentsOf: file), bytes)
                    let preparedRevision = revision
                    XCTAssertEqual(
                        try owner.dropRegularSplitTab(
                            in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4],
                            placement: Int32(7 + position), anchor: targets[0],
                            workspaceRevision: &revision, rowsRevision: &rows, commit: true), ids[4])
                    let result = try XCTUnwrap(owner.rawSnapshot)
                    let group = try XCTUnwrap(result.spaces[0].split(containing: ids[4]))
                    var expected = targets
                    expected.insert(ids[4], at: position)
                    XCTAssertEqual(group.tabIDs, expected)
                    XCTAssertEqual(group.layout, .automatic(tileCount: count + 1))
                    XCTAssertEqual(group.anchor, targets[0])
                    if let oldGroup { XCTAssertEqual(group.id, oldGroup.id) }
                    XCTAssertEqual(result.spaces[0].selectedTabID, ids[4])
                    XCTAssertEqual(result.spaces[0].tabs.map(\.id), ids)
                    XCTAssertEqual(owner.revision, preparedRevision + 1)
                    XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)), result)
                }
            }
        }
    }

    func testSidebarJoinPreservesPinEssentialFolderAndPerPaneProfileMetadata() throws {
        for variant in 0...2 {
            try withWorkspace { owner, original, _ in
                let space = original.spaces[0]
                let ids = space.tabs.map(\.id)
                try owner.mutate(in: owner.primaryWindowID) { workspace in
                    var otherProfile = workspace.profiles[0]
                    otherProfile.id = UUID()
                    workspace.profiles.append(otherProfile)
                    var moving = workspace.spaces[0].tabs[4]
                    moving.pinned = true
                    moving.pinnedURL = URL(string: "https://retained.example.test/pin")
                    moving.pinnedTitle = "Original pinned title"
                    moving.essential = variant == 1 ? true : nil
                    moving.folderID = variant == 2 ? space.folders[0].id : nil
                    moving.customTitle = "Retained custom title"
                    moving.icon = "⭐"
                    moving.muted = true
                    moving.profileID = otherProfile.id
                    workspace.spaces[0].tabs[4] = moving
                    workspace.spaces[0].tabs[1].profileID = workspace.profiles[0].id
                }
                let before = try XCTUnwrap(owner.rawSnapshot)
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                _ = try owner.dropRegularSplitTab(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4], placement: 7,
                    anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
                _ = try owner.dropRegularSplitTab(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4], placement: 7,
                    anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: true)
                let result = try XCTUnwrap(owner.rawSnapshot)
                var moving = try XCTUnwrap(result.spaces[0].tabs.first { $0.id == ids[4] })
                moving.lastVisitedAt = before.spaces[0].tabs[4].lastVisitedAt
                XCTAssertEqual(moving, before.spaces[0].tabs[4])
                XCTAssertEqual(result.spaces[0].tabs[1], before.spaces[0].tabs[1])
                XCTAssertEqual(result.spaces[0].activeSplit?.tabIDs, [ids[4], ids[1]])
            }
        }
    }

    func testSidebarJoinRejectsSelfGroupedFullForeignAndUnknownSlotsWithoutWrites() throws {
        for variant in 0...7 {
            try withWorkspace { owner, original, file in
                let space = original.spaces[0]
                let ids = space.tabs.map(\.id)
                if variant == 1 || variant == 2 {
                    try owner.mutate(in: owner.primaryWindowID) { workspace in
                        let group = variant == 1 ? [ids[3], ids[4]] : Array(ids[0...3])
                        _ = workspace.spaces[0].applySplit(
                            group, layout: .automatic(tileCount: group.count), focus: group[0], beside: group[0])
                    }
                }
                let before = owner.rawSnapshot
                let bytes = try Data(contentsOf: file)
                let anchor = variant == 0 ? ids[4] : variant == 3 ? UUID() : ids[1]
                let placement: Int32 = variant == 4 ? 11 : variant == 5 ? -1 : variant == 6 ? 12 : 7
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                XCTAssertThrowsError(
                    try owner.dropRegularSplitTab(
                        in: nil, expectedSpace: space.id, selected: ids[0], moving: variant == 7 ? UUID() : ids[4],
                        placement: placement, anchor: anchor,
                        workspaceRevision: &revision, rowsRevision: &rows, commit: false))
                XCTAssertEqual(owner.rawSnapshot, before)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
            }
        }
    }

    func testSidebarJoinCommitRefusesChangedTargetOrderAndSaveFailureAtomically() throws {
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            try owner.mutate(in: owner.primaryWindowID) { workspace in
                _ = workspace.spaces[0].applySplit(
                    [ids[1], ids[2]], layout: .sideBySide, focus: ids[1], beside: ids[1])
            }
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            _ = try owner.dropRegularSplitTab(
                in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4], placement: 8,
                anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            try owner.mutate(in: owner.primaryWindowID) { workspace in
                _ = workspace.spaces[0].applySplit(
                    [ids[2], ids[1]], layout: .sideBySide, focus: ids[1], beside: ids[1])
            }
            let changed = owner.rawSnapshot
            let bytes = try Data(contentsOf: file)
            XCTAssertThrowsError(
                try owner.dropRegularSplitTab(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4], placement: 8,
                    anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: true))
            XCTAssertEqual(owner.rawSnapshot, changed)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            _ = try owner.dropRegularSplitTab(
                in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4], placement: 7,
                anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            let before = owner.rawSnapshot
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertThrowsError(
                try owner.dropRegularSplitTab(
                    in: nil, expectedSpace: space.id, selected: ids[0], moving: ids[4], placement: 7,
                    anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: true))
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testRegisteredChildSidebarJoinPreservesPrimarySelection() throws {
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 3, target: ids[3].uuidString)
            let primary = try XCTUnwrap(owner.commandSnapshot(in: nil))
            let childBefore = try XCTUnwrap(owner.regularWindowSnapshot(child.id))
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            _ = try owner.dropRegularSplitTab(
                in: child.id, expectedSpace: space.id, selected: ids[3], moving: ids[4], placement: 8,
                anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            XCTAssertEqual(owner.commandSnapshot(in: nil), primary)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id), childBefore)
            _ = try owner.dropRegularSplitTab(
                in: child.id, expectedSpace: space.id, selected: ids[3], moving: ids[4], placement: 8,
                anchor: ids[1], workspaceRevision: &revision, rowsRevision: &rows, commit: true)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].activeSplit?.tabIDs, [ids[1], ids[4]])
            XCTAssertEqual(owner.commandSnapshot(in: nil)?.spaces[0].selectedTabID, primary.spaces[0].selectedTabID)
            XCTAssertEqual(owner.commandSnapshot(in: nil)?.spaces[0].visibleTabIDs, primary.spaces[0].visibleTabIDs)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(saved.spaces[0].selectedTabID, primary.spaces[0].selectedTabID)
            XCTAssertEqual(saved.spaces[0].tabs.map(\.id), ids)
        }
    }

    func testGenericSidebarEdgesUseTheActualSplitAnchorWithoutChangingSelection() throws {
        for after in [false, true] {
            for metadata in 0...2 {
                try withWorkspace { owner, original, file in
                    let space = original.spaces[0]
                    let ids = space.tabs.map(\.id)
                    let anchor = ids[2]
                    let members = [ids[1], anchor]
                    try owner.mutate(in: owner.primaryWindowID) { workspace in
                        if metadata > 0 {
                            workspace.spaces[0].tabs[2].pinned = true
                            workspace.spaces[0].tabs[2].pinnedURL = workspace.spaces[0].tabs[2].url
                            workspace.spaces[0].tabs[2].essential = metadata == 2 ? true : nil
                        }
                        _ = workspace.spaces[0].applySplit(
                            members, layout: .sideBySide, focus: anchor, beside: anchor)
                    }
                    let before = try XCTUnwrap(owner.rawSnapshot)
                    let group = try XCTUnwrap(before.spaces[0].split(containing: anchor))
                    let bytes = try Data(contentsOf: file)
                    try owner.regularSidebarAction(
                        in: nil, expectedSpace: space.id, kind: after ? 261 : 260, item: ids[4], anchor: anchor)
                    XCTAssertEqual(owner.rawSnapshot, before)
                    XCTAssertEqual(try Data(contentsOf: file), bytes)
                    try owner.regularSidebarAction(
                        in: nil, expectedSpace: space.id, kind: after ? 5 : 4, item: ids[4], anchor: anchor)
                    let result = try XCTUnwrap(owner.rawSnapshot)
                    XCTAssertEqual(result.spaces[0].selectedTabID, ids[0])
                    XCTAssertEqual(result.spaces[0].visibleTabIDs, [ids[0]])
                    XCTAssertEqual(result.spaces[0].split(containing: anchor), group)
                    XCTAssertNil(result.spaces[0].split(containing: ids[4]))
                    XCTAssertEqual(
                        Dictionary(uniqueKeysWithValues: result.spaces[0].tabs.map { ($0.id, $0) }),
                        Dictionary(uniqueKeysWithValues: before.spaces[0].tabs.map { ($0.id, $0) }))
                    let rows = result.spaces[0].sidebarTabRows.map(\.id)
                    let source = try XCTUnwrap(rows.firstIndex(of: ids[4]))
                    let target = try XCTUnwrap(rows.firstIndex(of: anchor))
                    XCTAssertEqual(source, target + (after ? 1 : -1))
                    XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)), result)
                }
            }
        }
    }

    func testGenericSidebarEdgesRefuseAnInteriorSplitPaneAsRowAnchor() throws {
        try withWorkspace { owner, original, file in
            let space = original.spaces[0]
            let ids = space.tabs.map(\.id)
            try owner.mutate(in: owner.primaryWindowID) { workspace in
                _ = workspace.spaces[0].applySplit(
                    [ids[1], ids[2]], layout: .sideBySide, focus: ids[2], beside: ids[2])
            }
            let before = owner.rawSnapshot
            let bytes = try Data(contentsOf: file)
            for kind: Int32 in [260, 261, 4, 5] {
                XCTAssertThrowsError(
                    try owner.regularSidebarAction(
                        in: nil, expectedSpace: space.id, kind: kind, item: ids[4], anchor: ids[1]))
                XCTAssertEqual(owner.rawSnapshot, before)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
            }
        }
    }
}
