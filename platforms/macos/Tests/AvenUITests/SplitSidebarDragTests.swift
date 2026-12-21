import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class SplitSidebarDragTests: XCTestCase {
    func testSidebarOccludesContentEvenWhenItRejectsTheDropAndStillAllowsRowJoining() throws {
        let drag = TabDragSession(), moving = UUID(), anchor = UUID()
        let content = UUID(), sidebar = UUID(), row = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        drag.register(
            content, frame: bounds, priority: 10,
            split: { id, point in
                SplitGeometry.preview(moving: id, at: point, in: bounds, ids: [anchor], layout: nil)
            }
        ) { _, _ in XCTFail("A sidebar drop reached the content") }
        drag.register(
            sidebar, frame: CGRect(x: 0, y: 0, width: 326, height: 600), priority: -1,
            isSidebar: true, accepts: { _, _ in false }
        ) { _, _ in XCTFail("Rejected sidebar drop") }
        drag.update(moving, at: CGPoint(x: 500, y: 200), startingAt: .zero, sourceFrame: .zero)
        XCTAssertNotNil(drag.splitPreview)
        let point = CGPoint(x: 120, y: 200)
        drag.update(moving, at: point, startingAt: .zero, sourceFrame: .zero)
        XCTAssertNil(drag.splitPreview)
        XCTAssertNil(drag.targetID)
        let plan = SidebarSplitDrop(anchor: anchor, ids: [anchor, moving], layout: .sideBySide)
        drag.register(
            row, frame: CGRect(x: 16, y: 180, width: 284, height: 37), priority: 2,
            cue: { _, _ in .splitRow(plan) }
        ) { _, _ in }
        XCTAssertEqual(drag.targetID, row)
        XCTAssertEqual(drag.sidebarSplit, plan)
        XCTAssertNil(drag.splitPreview)
        drag.cancel()
        drag.finish()
        drag.remove(sidebar)
        drag.remove(row)
        drag.update(moving, at: point, startingAt: .zero, sourceFrame: .zero)
        XCTAssertNotNil(drag.splitPreview, "Removing the overlay restores the content target")
        drag.cancel()
    }

    func testDragRevealBoundsRespectEitherEdgeAndWindowOrigin() {
        let bounds = CGRect(x: 30, y: 50, width: 1000, height: 600)
        for side in [SidebarPosition.left, .right] {
            let closed = WindowHoverRegion.sidebarDragFrame(in: bounds, position: side, width: 326, revealed: false)
            let open = WindowHoverRegion.sidebarDragFrame(in: bounds, position: side, width: 326, revealed: true)
            XCTAssertEqual(closed.width, 24)
            XCTAssertEqual(open.width, 326)
            XCTAssertEqual(open.minY, bounds.minY)
            XCTAssertEqual(open.height, bounds.height)
            XCTAssertTrue(open.contains(CGPoint(x: closed.midX, y: closed.midY)))
            XCTAssertEqual(side == .left ? open.minX : open.maxX, side == .left ? bounds.minX : bounds.maxX)
            XCTAssertFalse(open.contains(CGPoint(x: open.midX, y: bounds.minY - 1)))
        }
    }

    func testPaneDragRevealsHoldsAndLeavesEitherSidebarThenPromotesOnImmediateRelease() async throws {
        for side in [SidebarPosition.left, .right] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            let drag = TabDragSession()
            for index in 0..<3 {
                store.navigate("https://example.test/pane-\(index)")
                let id = try XCTUnwrap(store.selectedTab?.id)
                let page = QuickViewTestPage(id.uuidString)
                page.nativeView.wantsLayer = true
                page.nativeView.layer?.backgroundColor =
                    NSColor(
                        calibratedWhite: side == .left ? 0.96 : 0.12, alpha: 1
                    ).cgColor
                store.pages[id] = page
            }
            let ids = store.space.tabs.map(\.id), moving = ids[0]
            store.placeTab(moving, in: .pins)
            store.placeTab(ids[1], in: .pins)
            store.applySplit(Array(ids.prefix(2)), layout: .sideBySide, focus: moving)
            XCTAssertTrue(try XCTUnwrap(store.tab(moving)).pinned)
            let page = try XCTUnwrap(store.pages[moving])
            store.setSidebarPosition(side)
            store.toggleSidebar()
            let host = NSHostingView(
                rootView: AvenView(store: store, drag: drag).environment(\.colorScheme, side == .left ? .light : .dark))
            let window = NSWindow(
                contentRect: CGRect(x: 100, y: 100, width: 1000, height: 700),
                styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            defer {
                drag.cancel(); window.contentView = nil; window.close(); store.shutdown()
                try? FileManager.default.removeItem(at: directory)
            }
            // Wait for SwiftUI to register the fixture's geometry. The pane drag below
            // must still acquire its target synchronously, before the next layout.
            func waitForFrame(_ label: String, matching predicate: (TabDragSession.Destination) -> Bool) async throws
                -> CGRect
            {
                let deadline = ContinuousClock.now + .seconds(2)
                var frame: CGRect?
                repeat {
                    host.layoutSubtreeIfNeeded()
                    frame = drag.destinations.values.first { predicate($0) && !$0.frame.isEmpty }?.frame
                    if frame != nil { break }
                    try await Task.sleep(for: .milliseconds(16))
                } while ContinuousClock.now < deadline
                return try XCTUnwrap(frame, "Missing \(label) frame on \(side), revealed=\(store.sidebarRevealed)")
            }
            _ = try await waitForFrame("initial split") { $0.split != nil }
            drag.update(ids[2], at: CGPoint(x: -100, y: -100), startingAt: .zero, sourceFrame: .zero)
            store.setSidebarRevealed(true)
            let sidebar = try await waitForFrame("revealed sidebar") { $0.isSidebar }
            let gutter = CGPoint(x: side == .left ? sidebar.minX + 1 : sidebar.maxX - 1, y: sidebar.midY)
            drag.update(ids[2], at: gutter, startingAt: gutter, sourceFrame: .zero)
            XCTAssertNil(drag.splitPreview, "An ordinary sidebar drag must not reach the underlying content")
            drag.cancel()
            drag.finish()
            store.setSidebarRevealed(false)
            try await Task.sleep(for: .milliseconds(280))
            let board = try XCTUnwrap(drag.destinations.values.first { $0.split != nil }?.frame)
            let start = CGPoint(x: board.midX, y: board.midY)
            func move(_ point: CGPoint) {
                drag.update(moving, at: point, startingAt: start, sourceFrame: board, fromSplit: true)
            }
            let edge = CGPoint(x: side == .left ? 20 : 980, y: 400)
            move(edge)
            XCTAssertTrue(store.sidebarRevealed)
            XCTAssertNil(drag.splitPreview)
            XCTAssertNotNil(drag.targetID, "The reveal must register a drop target before its first layout")
            move(CGPoint(x: side == .left ? 150 : 850, y: 400))
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(store.sidebarRevealed, "Hover exit must not close a sidebar held by a pane drag")
            XCTAssertNil(drag.splitPreview)
            if let path = ProcessInfo.processInfo.environment["AVEN_SPLIT_RENDERS"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let directory = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: directory.appendingPathComponent("sidebar-\(side == .left ? "left" : "right").png"))
            }
            move(start)
            XCTAssertFalse(store.sidebarRevealed)
            try await Task.sleep(for: .milliseconds(40))
            move(edge)
            drag.finish()
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertNil(store.space.split(containing: moving))
            XCTAssertFalse(try XCTUnwrap(store.tab(moving)).pinned)
            XCTAssertTrue(store.pages[moving] === page)
            XCTAssertEqual(Set(store.space.tabs.map(\.id)), Set(ids))
            XCTAssertEqual(
                try Workspace.load(from: directory.appendingPathComponent("workspace.json")), store.workspace)
            try store.workspace.validate()
        }
    }

    func testARefusedQueuedSidebarDropCannotDetachThePane() async {
        let drag = TabDragSession(), moving = UUID()
        var allowed = true
        drag.detachSplit = { _ in XCTFail("Refused drop detached its pane") }
        drag.register(
            UUID(), frame: CGRect(x: 0, y: 0, width: 300, height: 600), priority: 0,
            isSidebar: true, accepts: { _, _ in allowed }
        ) { _, _ in XCTFail("Refused drop committed") }
        drag.update(moving, at: CGPoint(x: 50, y: 300), startingAt: .zero, sourceFrame: .zero, fromSplit: true)
        drag.finish()
        allowed = false
        let completed = expectation(description: "Queued drop checked")
        DispatchQueue.main.async {
            XCTAssertNil(drag.tabID); completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 1)
    }
}
