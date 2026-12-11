import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class TabSelectionViewTests: XCTestCase {
    @MainActor
    func testSingleAndSelectedPinsLeaveTheirFolderAtTheDisplayedBoundary() async throws {
        for multiple in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { store.shutdown() }
            store.addFolder(name: "A"); store.addFolder(name: "B")
            let a = store.space.folders[0].id, b = store.space.folders[1].id
            for name in ["first", "last"] {
                store.navigate("https://example.test/" + name)
                store.placeTab(try XCTUnwrap(store.selectedTab?.id), in: .folder(a))
            }
            let children = store.space.tabs.map(\.id)
            let moving = try XCTUnwrap(children.last)
            let ids = multiple ? children : [moving]
            let drag = TabDragSession()
            let host = NSHostingView(
                rootView: TabList(store: store, edit: { _ in }).environmentObject(drag)
                    .overlay { TabDragOverlay(store: store).environmentObject(drag) }
                    .transaction { $0.disablesAnimations = true }
                    .background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 440), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { drag.cancel(); window.contentView = nil; window.close() }
            host.frame = CGRect(x: 0, y: 0, width: 300, height: 440)
            try await settle(host)
            drag.update(
                moving, at: .zero, startingAt: CGPoint(x: 100, y: 97),
                sourceFrame: CGRect(x: 24, y: 80, width: 268, height: 37), tabs: ids)
            try await settle(host)
            let destination = try XCTUnwrap(
                drag.destinations.values.first { candidate in
                    let point = CGPoint(x: candidate.frame.midX, y: candidate.frame.minY + 4)
                    if case .insertion(_, .pins, let before, _) = candidate.cue?(moving, point) { return before == b }
                    return false
                })
            let point = CGPoint(x: destination.frame.midX, y: destination.frame.minY + 4)
            drag.update(
                moving, at: point, startingAt: CGPoint(x: 100, y: 97),
                sourceFrame: CGRect(x: 24, y: 80, width: 268, height: 37))
            XCTAssertNotNil(drag.targetID)
            XCTAssertEqual(try XCTUnwrap(drag.insertionFrame).minX, 8, accuracy: 0.5)
            drag.finish()
            try await settle(host)
            XCTAssertTrue(
                store.space.tabs.filter { ids.contains($0.id) }.allSatisfy { $0.folderID == nil && $0.pinned })
            XCTAssertEqual(store.space.pinnedItems, [.folder(a)] + ids.map { .tab($0) } + [.folder(b)])
            let restored = try WorkspaceSnapshot.decode(Data(contentsOf: store.workspaceURL)).workspace
            XCTAssertEqual(restored.spaces[0].pinnedOrder, store.space.pinnedOrder)
            try render(host, name: multiple ? "group-between-folders" : "pin-between-folders")
            try store.workspace.validate()
        }
    }

    @MainActor
    func testEmptySidebarClickClearsSelectionWithoutChangingTheActiveTab() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/first")
        let first = try XCTUnwrap(store.selectedTab?.id)
        store.navigate("https://example.test/active")
        let active = try XCTUnwrap(store.selectedTab?.id)
        store.selectSidebarTab(first, individual: true)
        let before = store.workspace
        let drag = TabDragSession()
        let host = NSHostingView(
            rootView: TabList(store: store, edit: { _ in }).environmentObject(drag)
                .background(Color(nsColor: .windowBackgroundColor)))
        let bounds = NSRect(x: 0, y: 0, width: 300, height: 420)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0.01
        window.makeKeyAndOrderFront(nil)
        window.becomeKey()
        defer { drag.cancel(); window.contentView = nil; window.close() }
        host.frame = bounds
        try await settle(host)
        func click(y: CGFloat) throws {
            let local = CGPoint(x: 150, y: host.isFlipped ? y : bounds.height - y)
            let point = host.convert(local, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                NSApplication.shared.sendEvent(event)
            }
        }
        try click(y: 340)
        try await settle(host)
        XCTAssertTrue(store.selectedSidebarTabIDs.isEmpty)
        XCTAssertEqual(store.selectedTab?.id, active)
        XCTAssertEqual(store.workspace, before)
        try render(host, name: "after-empty-click")
        try click(y: 120)
        try await settle(host)
        XCTAssertEqual(store.selectedTab?.id, first, "The background action must not swallow tab buttons")
    }

    @MainActor
    func testInactiveSplitCloseOnlyClosesSelectedPanesAndOtherSelectedTabs() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for name in ["a", "b", "c"] { store.navigate("https://example.test/" + name) }
        let ids = store.space.tabs.map(\.id)
        store.applySplit(Array(ids.prefix(2)), layout: .automatic(tileCount: 2), focus: ids[0])
        let split = try XCTUnwrap(store.space.splits.first)
        store.selectTab(ids[2]); store.selectSidebarTab(ids[0], individual: true)
        XCTAssertTrue(SplitSidebarSelection.participates(split, selection: store.selectedSidebarTabIDs))
        SplitSidebarSelection.close(split, in: store.space.id, store: store)
        XCTAssertEqual(store.space.tabs.map(\.id), [ids[1]])
        try store.workspace.validate()
    }

    @MainActor
    func testSplitDragResolvesTheGrabbedPaneAndPreservesOrdinaryGroupDragging() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for name in ["a", "b", "c"] { store.navigate("https://example.test/" + name) }
        let ids = store.space.tabs.map(\.id)
        store.applySplit(Array(ids.prefix(2)), layout: .automatic(tileCount: 2), focus: ids[0])
        let split = try XCTUnwrap(store.space.splits.first)
        let frame = CGRect(x: 20, y: 0, width: 280, height: 37)
        let selection = [ids[0], ids[2]]
        let first = SplitSidebarSelection.drag(split, selection: selection, at: CGPoint(x: 80, y: 18), frame: frame)
        XCTAssertEqual(first.id, ids[0]); XCTAssertEqual(first.selection, selection); XCTAssertFalse(first.fromSplit)
        let second = SplitSidebarSelection.drag(split, selection: selection, at: CGPoint(x: 230, y: 18), frame: frame)
        XCTAssertEqual(second.id, ids[1]); XCTAssertEqual(second.selection, [ids[1]]); XCTAssertTrue(second.fromSplit)
        let ordinary = SplitSidebarSelection.drag(split, selection: [], at: CGPoint(x: 230, y: 18), frame: frame)
        XCTAssertEqual(ordinary.id, split.anchor); XCTAssertFalse(ordinary.fromSplit)
        // Detachment must resolve the pane's owning Space, including a nonactive manager column.
        let original = store.space.id
        store.addSpace(name: "Other", profileID: store.space.profileID)
        store.unsplitTab(ids[1])
        XCTAssertTrue(try XCTUnwrap(store.workspace.spaces.first(where: { $0.id == original })).splits.isEmpty)
        try store.workspace.validate()
    }

    @MainActor
    func testGroupPayloadSurvivesQueuedDropAndCancellationClearsEveryGhost() async {
        let drag = TabDragSession(), first = UUID(), second = UUID(), target = UUID()
        var received = [UUID]()
        drag.register(target, frame: CGRect(x: 200, y: 0, width: 100, height: 100), priority: 0) { id, _ in
            received = drag.movingIDs(for: id)
        }
        drag.update(
            first, at: CGPoint(x: 220, y: 20), startingAt: .zero,
            sourceFrame: CGRect(x: 0, y: 0, width: 200, height: 37), tabs: [first, second])
        XCTAssertTrue(drag.contains(first)); XCTAssertTrue(drag.contains(second))
        drag.finish()
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(received, [first, second])
        XCTAssertTrue(drag.tabIDs.isEmpty)
        drag.update(second, at: .zero, startingAt: .zero, sourceFrame: .zero, tabs: [first, second])
        drag.cancel()
        XCTAssertFalse(drag.contains(first)); XCTAssertFalse(drag.contains(second))
        XCTAssertTrue(drag.tabIDs.isEmpty)
    }

    func testGroupEssentialsPreviewHonorsCapacityAndKeepsBlockOrder() throws {
        let ids = (0..<12).map { _ in UUID() }
        let full = EssentialsLayout(ids: ids, width: 300)
        XCTAssertNil(full.preview([ids[0], UUID()], at: .zero))
        let reordered = try XCTUnwrap(full.preview([ids[0], ids[1]], at: CGPoint(x: 290, y: 130)))
        XCTAssertEqual(Set(reordered.ids), Set(ids))
        XCTAssertEqual(Array(reordered.ids.suffix(2)), [ids[0], ids[1]])
        let incoming = [UUID(), UUID()]
        XCTAssertEqual(
            EssentialsLayout(ids: Array(ids.prefix(3)), width: 300).preview(incoming, at: .zero)?.ids,
            Array(ids.prefix(3)) + incoming)
    }

    @MainActor
    func testSelectedPinAndTabsRenderAndDragIntoAFolderTogether() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/one")
        let first = try XCTUnwrap(store.selectedTab?.id)
        store.placeTab(first, in: .pins)
        store.navigate("https://example.test/two")
        let second = try XCTUnwrap(store.selectedTab?.id)
        store.navigate("https://example.test/three")
        let third = try XCTUnwrap(store.selectedTab?.id)
        store.addFolder(name: "Reading")
        let folder = try XCTUnwrap(store.space.folders.first?.id)
        store.selectTab(first)
        store.selectSidebarTab(third, range: true)
        XCTAssertEqual(store.selectedSidebarTabIDs, [first, second, third])
        for (name, width, scheme) in [
            ("light", 300.0, ColorScheme.light), ("dark", 300.0, .dark), ("narrow", 200.0, .light),
        ] {
            let drag = TabDragSession()
            let host = NSHostingView(
                rootView: VStack(spacing: 8) {
                    EssentialsGrid(store: store, edit: { _ in })
                    TabList(store: store, edit: { _ in })
                }.environmentObject(drag).environment(\.colorScheme, scheme)
                    .overlay { TabDragOverlay(store: store).environmentObject(drag) }
                    .transaction { $0.disablesAnimations = true }
                    .background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: 440), styleMask: [.borderless],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = host
            defer { drag.cancel(); window.contentView = nil; window.close() }
            host.frame = CGRect(x: 0, y: 0, width: width, height: 440)
            try await settle(host)
            try render(host, name: "selection-\(name)")
            if name == "light" {
                let group = store.selectedSidebarTabIDs
                drag.update(
                    first, at: .zero, startingAt: CGPoint(x: width / 2, y: 18),
                    sourceFrame: CGRect(x: 8, y: 0, width: width - 16, height: 37),
                    tabs: group)
                try await settle(host)
                let destination = try XCTUnwrap(
                    drag.destinations.values.first { candidate in
                        let point = CGPoint(x: candidate.frame.midX, y: candidate.frame.midY)
                        if case .insertion(_, .folder(let id), _, _) = candidate.cue?(first, point) {
                            return id == folder
                        }
                        return false
                    })
                let point = CGPoint(x: destination.frame.midX, y: destination.frame.midY)
                drag.update(
                    first, at: point, startingAt: CGPoint(x: width / 2, y: 18),
                    sourceFrame: CGRect(x: 8, y: 0, width: width - 16, height: 37),
                    tabs: group)
                XCTAssertNotNil(drag.targetID)
                try await settle(host)
                try render(host, name: "group-drag-light")
                drag.finish()
                try await settle(host)
                XCTAssertEqual(store.space.tabs.filter { $0.folderID == folder }.map(\.id), group)
                try store.workspace.validate()
                // Restore the same selection fixture for the other appearance captures.
                store.placeSidebarTabs(group, in: .tabs, inSpace: store.space.id)
                store.placeTab(first, in: .pins)
                store.selectTab(first); store.selectSidebarTab(third, range: true)
            }
        }
    }

    @MainActor
    private func settle(_ host: NSView) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
    }

    @MainActor
    private func render(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["AVEN_SELECTION_RENDERS"] else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
