import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class PrivateSplitBridgeTests: XCTestCase {
    private func fixture(_ body: (DesktopWorkspace, DesktopPrivateWindow, URL, Data) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("regular.json")
        let workspace = Workspace()
        let bytes = try JSONEncoder().encode(workspace)
        try bytes.write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let window = try DesktopPrivateWindow(owner: owner, source: workspace)
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        for index in 0..<5 {
            _ = try window.apply(
                .addTab, id: space.uuidString, value: "https://private\(index).example.test/",
                argument: "Private \(index)")
        }
        try body(owner, window, file, bytes)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(owner.rawSnapshot, workspace)
    }

    func testPrivateMenusAndOrderedDropKeepIdentityProfileAndRegularFile() throws {
        try fixture { _, window, _, _ in
            let before = try XCTUnwrap(window.snapshot)
            let selected = try XCTUnwrap(before.spaces[0].selectedTabID)
            let profile = before.spaces[0].profileID
            var revision: UInt64 = 0
            XCTAssertNil(
                try window.split(
                    phase: 0, operation: 0, selected: selected, target: selected,
                    value: "", order: [], expectedRevision: &revision))
            XCTAssertEqual(window.snapshot, before)
            XCTAssertEqual(
                try window.split(
                    phase: 1, operation: 0, selected: selected, target: selected,
                    value: "", order: [], expectedRevision: &revision), selected)
            let copied = try XCTUnwrap(window.snapshot)
            XCTAssertEqual(copied.spaces[0].tabs.count, before.spaces[0].tabs.count + 1)
            XCTAssertEqual(copied.profiles, before.profiles)
            XCTAssertEqual(copied.spaces[0].profileID, profile)
            XCTAssertTrue(
                copied.spaces[0].tabs.allSatisfy {
                    !$0.pinned && !$0.isEssential && $0.folderID == nil && $0.profileID == nil
                })
            var ids = try XCTUnwrap(copied.spaces[0].activeSplit?.tabIDs)
            let incoming = before.spaces[0].tabs[0].id
            _ = try window.split(
                phase: 0, operation: 9, selected: selected, target: incoming,
                value: "columns", order: ids + [incoming], expectedRevision: &revision)
            _ = try window.split(
                phase: 1, operation: 9, selected: selected, target: incoming,
                value: "columns", order: ids + [incoming], expectedRevision: &revision)
            ids.append(incoming)
            let trio = try XCTUnwrap(window.snapshot?.spaces[0].activeSplit)
            for (operation, value) in [(Int32(1), "topRow"), (5, "")] {
                _ = try window.split(
                    phase: 0, operation: operation, selected: incoming, target: trio.id,
                    value: value, order: [], expectedRevision: &revision)
                _ = try window.split(
                    phase: 1, operation: operation, selected: incoming, target: trio.id,
                    value: value, order: [], expectedRevision: &revision)
                XCTAssertEqual(Set(try XCTUnwrap(window.snapshot?.spaces[0].activeSplit?.tabIDs)), Set(ids))
                XCTAssertEqual(window.snapshot?.spaces[0].selectedTabID, incoming)
            }
            let current = try XCTUnwrap(window.snapshot)
            _ = try window.split(
                phase: 0, operation: 10, selected: incoming, target: incoming,
                value: "", order: [], expectedRevision: &revision)
            _ = try window.split(
                phase: 1, operation: 10, selected: incoming, target: incoming,
                value: "", order: [], expectedRevision: &revision)
            let detached = try XCTUnwrap(window.snapshot)
            XCTAssertNil(detached.spaces[0].split(containing: incoming))
            XCTAssertNotEqual(detached.spaces[0].selectedTabID, incoming)
            XCTAssertEqual(Set(detached.spaces[0].tabs.map(\.id)), Set(current.spaces[0].tabs.map(\.id)))
            XCTAssertEqual(
                Dictionary(uniqueKeysWithValues: detached.spaces[0].tabs.map { ($0.id, $0.url) }),
                Dictionary(uniqueKeysWithValues: current.spaces[0].tabs.map { ($0.id, $0.url) }))
        }
    }

    func testDuplicateAndCloseInactivePrivateGridKeepOtherSelectionAndRegularFile() throws {
        try fixture { _, window, _, _ in
            let space = try XCTUnwrap(window.snapshot?.spaces.first)
            let ids = space.tabs.map(\.id)
            var revision: UInt64 = 0
            func apply(_ action: Int32, _ id: UUID, order: [UUID] = []) throws {
                let selected = window.snapshot?.spaces[0].selectedTabID
                for phase: Int32 in [0, 1] {
                    _ = try window.split(
                        phase: phase, operation: action, selected: selected, target: id, value: "", order: order,
                        expectedRevision: &revision)
                }
            }
            for id in ids.prefix(3) { try apply(0, id) }
            let grid = try XCTUnwrap(window.snapshot?.spaces[0].activeSplit)
            XCTAssertEqual(grid.tabIDs, [ids[4], ids[0], ids[1], ids[2]])
            try apply(16, ids[0])
            let duplicated = try XCTUnwrap(window.snapshot?.spaces[0])
            let copy = try XCTUnwrap(duplicated.tabs.last)
            XCTAssertFalse(ids.contains(copy.id))
            XCTAssertEqual(copy.url, space.tabs[0].url)
            XCTAssertNil(copy.profileID)
            XCTAssertEqual(duplicated.selectedTabID, copy.id)
            XCTAssertEqual(duplicated.splits, [grid])
            XCTAssertThrowsError(try apply(15, grid.id, order: Array(grid.tabIDs.reversed())))
            XCTAssertEqual(window.snapshot?.spaces[0], duplicated)
            try apply(15, grid.id, order: grid.tabIDs)
            let closed = try XCTUnwrap(window.snapshot?.spaces[0])
            XCTAssertEqual(closed.tabs.map(\.id), [ids[3], copy.id])
            XCTAssertEqual(closed.selectedTabID, copy.id)
            XCTAssertTrue(closed.splits.isEmpty)
        }
    }

    func testPrivateCloseTileRequiresTheOriginalGroupAndRevision() throws {
        try fixture { _, window, _, _ in
            let space = try XCTUnwrap(window.snapshot?.spaces.first)
            let ids = space.tabs.map(\.id)
            let selected = try XCTUnwrap(space.selectedTabID)
            var revision: UInt64 = 0
            func apply(_ phase: Int32, _ action: Int32, _ id: UUID, _ order: [UUID]) throws {
                _ = try window.split(
                    phase: phase, operation: action, selected: window.snapshot?.spaces[0].selectedTabID, target: id,
                    value: "", order: order,
                    expectedRevision: &revision)
            }
            for phase: Int32 in [0, 1] { try apply(phase, 0, ids[0], []) }
            let group = try XCTUnwrap(window.snapshot?.spaces[0].activeSplit)
            XCTAssertThrowsError(try apply(0, 17, ids[1], group.tabIDs))
            XCTAssertThrowsError(try apply(0, 17, ids[0], Array(group.tabIDs.reversed())))
            try apply(0, 17, ids[0], group.tabIDs)
            _ = try window.apply(.updateTab, id: ids[0].uuidString, value: "", argument: "Changed")
            let changed = window.snapshot
            XCTAssertThrowsError(try apply(1, 17, ids[0], group.tabIDs))
            XCTAssertEqual(window.snapshot, changed)
            for phase: Int32 in [0, 1] { try apply(phase, 17, ids[0], group.tabIDs) }
            XCTAssertThrowsError(try apply(1, 17, ids[0], group.tabIDs))
            let result = try XCTUnwrap(window.snapshot?.spaces.first)
            XCTAssertEqual(result.tabs.map(\.id), Array(ids.dropFirst()))
            XCTAssertEqual(result.selectedTabID, selected)
            XCTAssertTrue(result.splits.isEmpty)
        }
    }

    func testPrivateRefusalsGenerationAndPreviewRemainPure() throws {
        try fixture { _, window, _, _ in
            let before = try XCTUnwrap(window.snapshot)
            let ids = before.spaces[0].tabs.map(\.id)
            let selected = try XCTUnwrap(before.spaces[0].selectedTabID)
            var revision: UInt64 = 0
            for (operation, target, value, order) in [
                (Int32(9), ids[0], "sideBySide", [ids[0], ids[0]]),
                (9, ids[0], "grid", ids),
                (9, UUID(), "sideBySide", [selected, UUID()]),
                (10, selected, "pins", []),
                (12, ids[0], "https://unexpected.private.example.test/", []),
                (99, selected, "", []),
            ] {
                XCTAssertThrowsError(
                    try window.split(
                        phase: 0, operation: operation, selected: selected, target: target,
                        value: value, order: order, expectedRevision: &revision))
                XCTAssertEqual(window.snapshot, before)
            }
            _ = try window.split(
                phase: 0, operation: 9, selected: selected, target: ids[0],
                value: "sideBySide", order: [selected, ids[0]], expectedRevision: &revision)
            _ = try window.apply(.selectTab, id: ids[1].uuidString, value: "", argument: "")
            let changed = window.snapshot
            XCTAssertThrowsError(
                try window.split(
                    phase: 1, operation: 9, selected: selected, target: ids[0],
                    value: "sideBySide", order: [selected, ids[0]], expectedRevision: &revision))
            XCTAssertEqual(window.snapshot, changed)
            var status: Int32 = 0
            let handle = OpaquePointer(Unmanaged.passUnretained(window).toOpaque())
            let result = UUID().uuidString.withCString { generation in
                selected.uuidString.withCString { id in
                    applyDesktopPrivateSplit(handle, generation, 0, 0, id, id, nil, nil, 0, &revision, &status, nil)
                }
            }
            XCTAssertNil(result)
            XCTAssertNotEqual(status, 0)
            XCTAssertEqual(window.snapshot, changed)
        }
    }

    func testPrivateAppendCloseAndHoverExclusionUseExistingEphemeralOwner() throws {
        try fixture { _, window, _, _ in
            let before = try XCTUnwrap(window.snapshot)
            let source = try XCTUnwrap(before.spaces[0].selectedTabID)
            let page = UUID()
            let hover = try XCTUnwrap(
                window.hoverAction(
                    generation: window.generation, action: 0, source: source,
                    page: page, token: nil, address: "", title: ""))
            var revision: UInt64 = 0
            XCTAssertThrowsError(
                try window.split(
                    phase: 0, operation: 0, selected: source, target: source,
                    value: "", order: [], expectedRevision: &revision))
            XCTAssertEqual(window.snapshot, before)
            XCTAssertNotNil(
                window.hoverAction(
                    generation: window.generation, action: 4, source: hover,
                    page: page, token: nil, address: "", title: ""))
            // Opening the picker validates the source without inventing a URL.
            XCTAssertNil(
                try window.split(
                    phase: 0, operation: 14, selected: source, target: source,
                    value: "", order: [], expectedRevision: &revision))
            XCTAssertThrowsError(
                try window.split(
                    phase: 1, operation: 14, selected: source, target: source,
                    value: "", order: [], expectedRevision: &revision))
            XCTAssertThrowsError(
                try window.split(
                    phase: 0, operation: 12, selected: source, target: source,
                    value: "about:blank", order: [], expectedRevision: &revision))
            XCTAssertEqual(window.snapshot, before)
            _ = try window.split(
                phase: 0, operation: 12, selected: source, target: source,
                value: "https://appended.private.example.test/", order: [], expectedRevision: &revision)
            _ = try window.split(
                phase: 1, operation: 12, selected: source, target: source,
                value: "https://appended.private.example.test/", order: [], expectedRevision: &revision)
            let appended = try XCTUnwrap(window.snapshot)
            let fresh = try XCTUnwrap(appended.spaces[0].selectedTabID)
            XCTAssertNotEqual(fresh, source)
            XCTAssertEqual(appended.spaces[0].activeSplit?.tabIDs, [source, fresh])
            _ = try window.apply(.closeTab, id: fresh.uuidString, value: "", argument: "")
            XCTAssertEqual(window.snapshot?.spaces[0].tabs.map(\.id), before.spaces[0].tabs.map(\.id))
            XCTAssertNil(window.snapshot?.spaces[0].activeSplit)
            XCTAssertEqual(window.snapshot?.spaces[0].selectedTabID, source)
        }
    }
    func testPrivateFourPanesRefuseFifthAndStandalonePlacementKeepsGroups() throws {
        try fixture { _, window, _, _ in
            let before = try XCTUnwrap(window.snapshot)
            let ids = before.spaces[0].tabs.map(\.id)
            var selected = try XCTUnwrap(before.spaces[0].selectedTabID)
            var revision: UInt64 = 0
            var order = [selected]
            for (id, layout) in zip(ids.prefix(3), ["sideBySide", "columns", "grid"]) {
                order.append(id)
                _ = try window.split(
                    phase: 0, operation: 9, selected: selected, target: id,
                    value: layout, order: order, expectedRevision: &revision)
                _ = try window.split(
                    phase: 1, operation: 9, selected: selected, target: id,
                    value: layout, order: order, expectedRevision: &revision)
                selected = id
            }
            let four = try XCTUnwrap(window.snapshot)
            let standalone = ids[3]
            XCTAssertEqual(four.spaces[0].activeSplit?.tabIDs.count, 4)
            XCTAssertThrowsError(
                try window.split(
                    phase: 0, operation: 14, selected: selected, target: selected,
                    value: "", order: [], expectedRevision: &revision))
            XCTAssertThrowsError(
                try window.split(
                    phase: 0, operation: 9, selected: selected, target: standalone,
                    value: "grid", order: order + [standalone], expectedRevision: &revision))
            _ = try window.split(
                phase: 0, operation: 13, selected: selected, target: standalone,
                value: "", order: [], expectedRevision: &revision)
            XCTAssertEqual(window.snapshot, four)
            for operation in [Int32(10), 11] {
                _ = try window.split(
                    phase: 0, operation: operation, selected: selected, target: standalone,
                    value: "", order: [try XCTUnwrap(four.spaces[0].activeSplit?.anchor)], expectedRevision: &revision)
                _ = try window.split(
                    phase: 1, operation: operation, selected: selected, target: standalone,
                    value: "", order: [try XCTUnwrap(four.spaces[0].activeSplit?.anchor)], expectedRevision: &revision)
                let current = try XCTUnwrap(window.snapshot)
                XCTAssertEqual(current.spaces[0].activeSplit, four.spaces[0].activeSplit)
                XCTAssertEqual(current.spaces[0].selectedTabID, selected)
                XCTAssertEqual(Set(current.spaces[0].tabs.map(\.id)), Set(four.spaces[0].tabs.map(\.id)))
            }
            let current = try XCTUnwrap(window.snapshot)
            var token: UInt64 = 0
            _ = try window.split(
                phase: 0, operation: 13, selected: selected, target: standalone,
                value: "", order: [], expectedRevision: &token)
            _ = try window.apply(
                .updateTab, id: standalone.uuidString, value: "https://changed.private.example.test/",
                argument: "changed")
            let changed = window.snapshot
            XCTAssertThrowsError(
                try window.split(
                    phase: 1, operation: 10, selected: selected, target: standalone,
                    value: "", order: [], expectedRevision: &token))
            XCTAssertEqual(window.snapshot, changed)
            XCTAssertNotEqual(window.snapshot, current)
        }
    }

}
