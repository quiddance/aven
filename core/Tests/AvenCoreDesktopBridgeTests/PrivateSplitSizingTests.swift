import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class PrivateSplitSizingTests: XCTestCase {
    private let sizing = SplitSizing(primary: 0.6, secondary: 0.4, gridAxis: .rows)

    private func populated(_ owner: DesktopWorkspace) throws -> DesktopPrivateWindow {
        let window = try DesktopPrivateWindow(owner: owner, source: XCTUnwrap(owner.rawSnapshot))
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        for index in 0..<4 {
            _ = try window.apply(
                .addTab, id: space.uuidString, value: "https://private\(index).example.test/", argument: "Pane \(index)"
            )
        }
        let snapshot = try XCTUnwrap(window.snapshot)
        var selected = try XCTUnwrap(snapshot.spaces[0].selectedTabID)
        var revision: UInt64 = 0
        var order = [selected]
        for (id, layout) in zip(snapshot.spaces[0].tabs.prefix(3).map(\.id), ["sideBySide", "columns", "grid"]) {
            order.append(id)
            for phase in [Int32(0), 1] {
                _ = try window.split(
                    phase: phase, operation: 9, selected: selected, target: id, value: layout,
                    order: order, expectedRevision: &revision)
            }
            selected = id
        }
        return window
    }

    private func fixture(_ body: (DesktopWorkspace, DesktopPrivateWindow, URL, Data) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("regular.json")
        let bytes = try JSONEncoder().encode(Workspace())
        try bytes.write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        try body(owner, populated(owner), file, bytes)
        XCTAssertEqual(owner.rawSnapshot, before)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    private func resize(
        _ window: DesktopPrivateWindow, selected: UUID, split: UUID, phase: Int32,
        revision: inout UInt64, generation: UUID? = nil, axis: Int32 = 1
    ) -> Int32 {
        let handle = OpaquePointer(Unmanaged.passUnretained(window).toOpaque())
        return (generation ?? window.generation).uuidString.withCString { generation in
            selected.uuidString.withCString { selected in
                split.uuidString.withCString { split in
                    resizeDesktopPrivateSplit(
                        handle, generation, phase, selected, split,
                        sizing.primary, sizing.secondary, sizing.tertiary, axis, &revision)
                }
            }
        }
    }

    private func read(
        _ window: DesktopPrivateWindow, split: UUID, generation: UUID? = nil
    ) -> (Int32, [Double], Int32) {
        var primary = -1.0, secondary = -1.0, tertiary = -1.0
        var axis: Int32 = -1
        let handle = OpaquePointer(Unmanaged.passUnretained(window).toOpaque())
        let status = (generation ?? window.generation).uuidString.withCString { generation in
            split.uuidString.withCString { split in
                desktopPrivateSplitSizing(handle, generation, split, &primary, &secondary, &tertiary, &axis)
            }
        }
        return (status, [primary, secondary, tertiary], axis)
    }

    func testPreflightIsPureAndCommitIsNormalizedEphemeralAndSaveFree() throws {
        try fixture { _, window, file, bytes in
            let before = try XCTUnwrap(window.snapshot)
            let group = try XCTUnwrap(before.spaces[0].activeSplit)
            let selected = try XCTUnwrap(before.spaces[0].selectedTabID)
            let initialRevision = try XCTUnwrap(window.commandRevisions?.rows)
            var revision: UInt64 = 0
            XCTAssertEqual(resize(window, selected: selected, split: group.id, phase: 0, revision: &revision), 0)
            XCTAssertEqual(revision, initialRevision)
            XCTAssertEqual(window.commandRevisions?.rows, initialRevision)
            XCTAssertEqual(window.snapshot, before)
            XCTAssertEqual(try Data(contentsOf: file), bytes)

            let backup = file.appendingPathExtension("backup")
            try FileManager.default.moveItem(at: file, to: backup)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            defer {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.moveItem(at: backup, to: file)
            }
            XCTAssertEqual(resize(window, selected: selected, split: group.id, phase: 1, revision: &revision), 0)
            var expected = before
            expected.spaces[0].splits[0].sizing = sizing
            XCTAssertEqual(window.snapshot, expected)
            XCTAssertEqual(window.commandRevisions?.rows, initialRevision + 1)
            let result = read(window, split: group.id)
            XCTAssertEqual(result.0, 0)
            XCTAssertEqual(result.1, [0.6, 0.4, 0.5])
            XCTAssertEqual(result.2, 1)
            for commit in [false, true] {
                try window.resizeSplit(
                    selected: selected, split: group.id, sizing: SplitSizing(gridAxis: .rows),
                    expectedRevision: &revision, commit: commit)
            }
            XCTAssertEqual(window.snapshot, before)
            XCTAssertEqual(try Data(contentsOf: backup), bytes)
        }
    }

    func testQuickViewTitleAndNavigationUpdatesKeepSizingProjectionWhileResizeIsBlocked() throws {
        try fixture { _, window, _, _ in
            let group = try XCTUnwrap(window.snapshot?.spaces[0].activeSplit)
            let selected = try XCTUnwrap(window.snapshot?.spaces[0].selectedTabID)
            var revision: UInt64 = 0
            for phase in [Int32(0), 1] {
                XCTAssertEqual(
                    resize(window, selected: selected, split: group.id, phase: phase, revision: &revision), 0)
            }
            let page = UUID()
            _ = try XCTUnwrap(
                window.hoverAction(
                    generation: window.generation, action: 0, source: selected,
                    page: page, token: nil, address: "", title: ""))
            for address in ["", "https://navigation.private.example.test/"] {
                _ = try window.apply(.updateTab, id: selected.uuidString, value: address, argument: "While previewing")
                let before = window.snapshot
                XCTAssertEqual(before?.spaces[0].tabs.first(where: { $0.id == selected })?.title, "While previewing")
                if !address.isEmpty {
                    XCTAssertEqual(
                        before?.spaces[0].tabs.first(where: { $0.id == selected })?.url.absoluteString, address)
                }
                var projected: [UUID] = []
                withUnsafeMutablePointer(to: &projected) { ids in
                    window.visitSplits(
                        { context, id, _, _, _, _, _ in
                            guard let context, let group = UUID(uuidString: String(cString: id))
                            else { return XCTFail("Invalid private split projection") }
                            context.assumingMemoryBound(to: [UUID].self).pointee.append(group)
                        }, context: UnsafeMutableRawPointer(ids))
                }
                XCTAssertEqual(projected, Array(repeating: group.id, count: 4))
                for id in Set(projected) {
                    let result = read(window, split: id)
                    XCTAssertEqual(result.0, 0)
                    XCTAssertEqual(result.1, [0.6, 0.4, 0.5])
                    XCTAssertEqual(result.2, 1)
                }
                revision = try XCTUnwrap(window.commandRevisions?.rows)
                for phase in [Int32(0), 1] {
                    XCTAssertNotEqual(
                        resize(window, selected: selected, split: group.id, phase: phase, revision: &revision), 0)
                }
                XCTAssertEqual(window.snapshot, before)
            }
        }
    }

    func testInvalidStaleQuickViewAndVisitorUpdatesAreRefusedWithoutMutation() throws {
        try fixture { _, window, _, _ in
            let before = try XCTUnwrap(window.snapshot)
            let group = try XCTUnwrap(before.spaces[0].activeSplit)
            let selected = try XCTUnwrap(before.spaces[0].selectedTabID)
            var revision: UInt64 = 0
            for invalid in [
                SplitSizing(primary: .nan), SplitSizing(primary: .infinity), SplitSizing(primary: 0),
                SplitSizing(primary: 1), SplitSizing(secondary: 0.7),
            ] {
                XCTAssertThrowsError(
                    try window.resizeSplit(
                        selected: selected, split: group.id, sizing: invalid,
                        expectedRevision: &revision, commit: false))
            }
            for (selection, split) in [(UUID(), group.id), (selected, UUID())] {
                XCTAssertNotEqual(resize(window, selected: selection, split: split, phase: 0, revision: &revision), 0)
            }
            for (phase, axis) in [(Int32(2), Int32(1)), (0, 3)] {
                XCTAssertNotEqual(
                    resize(window, selected: selected, split: group.id, phase: phase, revision: &revision, axis: axis),
                    0)
            }
            XCTAssertEqual(window.snapshot, before)
            XCTAssertEqual(resize(window, selected: selected, split: group.id, phase: 0, revision: &revision), 0)
            _ = try window.apply(.updateTab, id: selected.uuidString, value: "", argument: "Changed")
            let changed = window.snapshot
            XCTAssertNotEqual(resize(window, selected: selected, split: group.id, phase: 1, revision: &revision), 0)
            XCTAssertEqual(window.snapshot, changed)

            let page = UUID()
            let hover = try XCTUnwrap(
                window.hoverAction(
                    generation: window.generation, action: 0, source: selected,
                    page: page, token: nil, address: "", title: ""))
            XCTAssertNotEqual(resize(window, selected: selected, split: group.id, phase: 0, revision: &revision), 0)
            XCTAssertEqual(read(window, split: group.id).0, 0)
            _ = window.hoverAction(
                generation: window.generation, action: 4, source: hover,
                page: page, token: nil, address: "", title: "")
            window.visitSplits(
                { context, _, _, _, _, _, _ in
                    guard let context else { return XCTFail("Missing private owner") }
                    let window = Unmanaged<DesktopPrivateWindow>.fromOpaque(context).takeUnretainedValue()
                    guard let group = window.snapshot?.spaces[0].activeSplit,
                        let selected = window.snapshot?.spaces[0].selectedTabID
                    else { return XCTFail("Missing private split") }
                    var revision: UInt64 = 0
                    do {
                        _ = try window.splitSizing(group.id)
                        XCTFail("Read during private visitor")
                    } catch {}
                    do {
                        try window.resizeSplit(
                            selected: selected, split: group.id, sizing: SplitSizing(),
                            expectedRevision: &revision, commit: false)
                        XCTFail("Resize during private visitor")
                    } catch {}
                }, context: Unmanaged.passUnretained(window).toOpaque())
            XCTAssertEqual(window.snapshot, changed)
        }
    }

    func testGenerationWindowIsolationAndLifetimeCannotReachRegularWorkspace() throws {
        var retained: DesktopPrivateWindow?
        var retainedGroup: UUID?
        var retainedSelected: UUID?
        try fixture { owner, window, _, _ in
            let group = try XCTUnwrap(window.snapshot?.spaces[0].activeSplit)
            let selected = try XCTUnwrap(window.snapshot?.spaces[0].selectedTabID)
            let other = try populated(owner)
            let otherBefore = other.snapshot
            var revision = try XCTUnwrap(window.commandRevisions?.rows)
            let before = window.snapshot
            for phase in [Int32(0), 1] {
                XCTAssertNotEqual(
                    resize(
                        window, selected: selected, split: group.id, phase: phase, revision: &revision,
                        generation: other.generation), 0)
            }
            XCTAssertEqual(window.snapshot, before)
            let wrongGeneration = read(window, split: group.id, generation: other.generation)
            XCTAssertNotEqual(wrongGeneration.0, 0)
            XCTAssertEqual(wrongGeneration.1, [-1, -1, -1])
            XCTAssertEqual(wrongGeneration.2, -1)
            XCTAssertNotEqual(read(other, split: group.id).0, 0)
            for phase in [Int32(0), 1] {
                XCTAssertEqual(
                    resize(window, selected: selected, split: group.id, phase: phase, revision: &revision), 0)
            }
            XCTAssertEqual(other.snapshot, otherBefore)
            var temporary: DesktopPrivateWindow? = try populated(owner)
            weak var released = temporary
            temporary = nil
            XCTAssertNil(released)
            let fresh = try populated(owner)
            XCTAssertNil(fresh.snapshot?.spaces[0].activeSplit?.sizing)
            retained = try populated(owner)
            retainedGroup = retained?.snapshot?.spaces[0].activeSplit?.id
            retainedSelected = retained?.snapshot?.spaces[0].selectedTabID
        }
        let orphan = try XCTUnwrap(retained)
        let group = try XCTUnwrap(retainedGroup)
        let selected = try XCTUnwrap(retainedSelected)
        var revision: UInt64 = 0
        XCTAssertNil(orphan.snapshot)
        XCTAssertNotEqual(read(orphan, split: group).0, 0)
        XCTAssertNotEqual(resize(orphan, selected: selected, split: group, phase: 0, revision: &revision), 0)
    }
}
