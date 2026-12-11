import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSplitSizingTests: XCTestCase {
    private func fixture(
        layout: SplitLayout = .grid, _ body: (DesktopWorkspace, URL) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        workspace.spaces[0].tabs = try (0..<4).map {
            AvenTab(url: try XCTUnwrap(URL(string: "https://pane\($0).example.test/")), title: "Pane \($0)")
        }
        let ids = workspace.spaces[0].tabs.map(\.id)
        _ = workspace.spaces[0].applySplit(
            Array(ids.prefix(layout.tileCount)), layout: layout, focus: ids[0], beside: nil)
        workspace.spaces[0].selectedTabID = ids[0]
        try JSONEncoder().encode(workspace).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    func testSplitDropPreviewsLeaveCommittedSizingAndOnlySameLayoutReorderRetainsIt() throws {
        for layout in [SplitLayout.sideBySide, .stacked, .columns] {
            try fixture(layout: .sideBySide) { owner, path in
                let space = try XCTUnwrap(owner.rawSnapshot?.spaces[0])
                let group = try XCTUnwrap(space.activeSplit)
                let selected = try XCTUnwrap(space.selectedTabID)
                let pane = group.tabIDs[1]
                let incoming = try XCTUnwrap(space.tabs.first { !group.tabIDs.contains($0.id) }?.id)
                let sizing = SplitSizing(primary: 0.64)
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                for commit in [false, true] {
                    try owner.resizeWindowSplit(
                        in: nil, space: space.id, selected: selected, split: group.id, sizing: sizing,
                        workspaceRevision: &revision, rowsRevision: &rows, commit: commit)
                }
                let original = try XCTUnwrap(owner.rawSnapshot)
                XCTAssertEqual(original.spaces[0].activeSplit?.sizing, sizing)
                let bytes = try Data(contentsOf: path)
                let savedRevision = owner.revision
                let moving = layout == .columns ? incoming : pane
                let order = layout == .columns ? [selected, incoming, pane] : [pane, selected]

                // Escape discards the last validated preview without a Core commit.
                for (previewLayout, previewOrder) in [(layout, order), (.stacked, [selected, pane])] {
                    let previewMoving = previewLayout == .columns ? incoming : pane
                    XCTAssertNil(
                        try owner.dropRegularWindowSplit(
                            in: nil, expectedSpace: space.id, selected: selected, moving: previewMoving,
                            layout: previewLayout, order: previewOrder,
                            workspaceRevision: &revision, rowsRevision: &rows, commit: false))
                    XCTAssertEqual(owner.rawSnapshot, original)
                    XCTAssertEqual(owner.revision, savedRevision)
                    XCTAssertEqual(try Data(contentsOf: path), bytes)
                }

                for commit in [false, true] {
                    let result = try owner.dropRegularWindowSplit(
                        in: nil, expectedSpace: space.id, selected: selected, moving: moving,
                        layout: layout, order: order, workspaceRevision: &revision, rowsRevision: &rows,
                        commit: commit)
                    XCTAssertEqual(result, commit ? moving : nil)
                }
                let committed = try XCTUnwrap(owner.rawSnapshot?.spaces[0].activeSplit)
                XCTAssertEqual(committed.tabIDs, order)
                XCTAssertEqual(committed.layout, layout)
                XCTAssertEqual(committed.sizing, layout == .sideBySide ? sizing : nil)
                XCTAssertEqual(owner.revision, savedRevision + 1)
                let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
                XCTAssertEqual(saved.spaces[0].activeSplit, committed)
            }
        }
    }

    func testSizingPreflightPersistenceAndDefaultNormalization() throws {
        try fixture { owner, path in
            let original = try XCTUnwrap(owner.snapshot)
            let space = original.spaces[0]
            let group = try XCTUnwrap(space.activeSplit)
            let selected = try XCTUnwrap(space.selectedTabID)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let sizing = SplitSizing(primary: 0.6, secondary: 0.4, gridAxis: .rows)
            let bytes = try Data(contentsOf: path)
            try owner.resizeWindowSplit(
                in: nil, space: space.id, selected: selected, split: group.id, sizing: sizing,
                workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            XCTAssertEqual(owner.snapshot, original)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            try owner.resizeWindowSplit(
                in: nil, space: space.id, selected: selected, split: group.id, sizing: sizing,
                workspaceRevision: &revision, rowsRevision: &rows, commit: true)
            let restored = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(restored.spaces[0].activeSplit?.sizing, sizing)
            XCTAssertEqual(restored.spaces[0].tabs, space.tabs)
            for commit in [false, true] {
                try owner.resizeWindowSplit(
                    in: nil, space: space.id, selected: selected, split: group.id,
                    sizing: SplitSizing(gridAxis: .rows), workspaceRevision: &revision,
                    rowsRevision: &rows, commit: commit)
            }
            XCTAssertNil(owner.snapshot?.spaces[0].activeSplit?.sizing)
        }
    }

    func testInvalidAndStaleSizingCannotChangeSavedState() throws {
        try fixture { owner, path in
            let space = try XCTUnwrap(owner.snapshot?.spaces[0])
            let group = try XCTUnwrap(space.activeSplit)
            let selected = try XCTUnwrap(space.selectedTabID)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let bytes = try Data(contentsOf: path)
            for sizing in [
                SplitSizing(primary: .nan), SplitSizing(primary: 0),
                SplitSizing(primary: .infinity), SplitSizing(secondary: 0.7),
            ] {
                XCTAssertThrowsError(
                    try owner.resizeWindowSplit(
                        in: nil, space: space.id, selected: selected, split: group.id, sizing: sizing,
                        workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            }
            XCTAssertThrowsError(
                try owner.resizeWindowSplit(
                    in: UUID(), space: space.id, selected: selected, split: group.id, sizing: SplitSizing(),
                    workspaceRevision: &revision, rowsRevision: &rows, commit: false))
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            try owner.resizeWindowSplit(
                in: nil, space: space.id, selected: selected, split: group.id, sizing: SplitSizing(),
                workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            try owner.mutate(in: owner.primaryWindowID) { $0.spaces[0].name = "Changed" }
            let changed = try Data(contentsOf: path)
            XCTAssertThrowsError(
                try owner.resizeWindowSplit(
                    in: nil, space: space.id, selected: selected, split: group.id,
                    sizing: SplitSizing(primary: 0.6, gridAxis: .columns),
                    workspaceRevision: &revision, rowsRevision: &rows, commit: true))
            XCTAssertEqual(try Data(contentsOf: path), changed)
        }
    }
    func testSaveFailureDoesNotPublishPreviewSizing() throws {
        try fixture { owner, path in
            let before = try XCTUnwrap(owner.snapshot)
            let space = before.spaces[0]
            let group = try XCTUnwrap(space.activeSplit)
            let selected = try XCTUnwrap(space.selectedTabID)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let sizing = SplitSizing(primary: 0.6, gridAxis: .rows)
            try owner.resizeWindowSplit(
                in: nil, space: space.id, selected: selected, split: group.id, sizing: sizing,
                workspaceRevision: &revision, rowsRevision: &rows, commit: false)
            let backup = path.appendingPathExtension("backup")
            try FileManager.default.moveItem(at: path, to: backup)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            defer {
                try? FileManager.default.removeItem(at: path)
                try? FileManager.default.moveItem(at: backup, to: path)
            }
            XCTAssertThrowsError(
                try owner.resizeWindowSplit(
                    in: nil, space: space.id, selected: selected, split: group.id, sizing: sizing,
                    workspaceRevision: &revision, rowsRevision: &rows, commit: true))
            XCTAssertEqual(owner.snapshot, before)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: backup)), before)
        }
    }

}
