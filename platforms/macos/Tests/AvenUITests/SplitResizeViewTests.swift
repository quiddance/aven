import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

@MainActor
final class SplitResizeViewTests: XCTestCase {
    private func fixture(_ layout: SplitLayout, dark: Bool = false) throws -> (
        AvenStore, NSHostingView<some View>, NSWindow, URL
    ) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        for index in 0..<layout.tileCount {
            store.navigate("https://example.test/pane-\(index)")
            let id = try XCTUnwrap(store.selectedTab?.id)
            let page = QuickViewTestPage(id.uuidString)
            page.url = store.selectedTab?.url
            page.nativeView.wantsLayer = true
            page.nativeView.layer?.backgroundColor = NSColor(calibratedWhite: dark ? 0.13 : 0.96, alpha: 1).cgColor
            store.pages[id] = page
        }
        let ids = store.space.tabs.map(\.id)
        store.applySplit(ids, layout: layout, focus: ids[0])
        let host = NSHostingView(
            rootView: SplitBoard(store: store, acceptsDrop: true)
                .environmentObject(TabDragSession())
                .preferredColorScheme(dark ? .dark : .light)
                .background(Color(nsColor: .windowBackgroundColor)))
        host.frame.size = NSSize(width: 720, height: 480)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        return (store, host, window, directory)
    }

    func testDraggingAwayFromTheGripCommitsOnlyOnReleaseAndEscapeRestoresTheSavedSize() async throws {
        let (store, host, window, directory) = try fixture(.sideBySide)
        defer {
            window.contentView = nil; window.close(); store.shutdown();
            try? FileManager.default.removeItem(at: directory)
        }
        window.makeKeyAndOrderFront(nil)
        window.becomeKey()
        NSApplication.shared.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(100))
        let split = try XCTUnwrap(store.space.activeSplit)
        let first = try XCTUnwrap(store.pages[split.tabIDs[0]])
        let original = first.nativeView.frame.width
        let saved = try Data(contentsOf: directory.appendingPathComponent("workspace.json"))
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws {
            let point = host.convert(NSPoint(x: x, y: host.bounds.maxY - 20), to: nil)
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            NSApplication.shared.sendEvent(event)
        }
        try mouse(.leftMouseDown, x: 360)
        try await Task.sleep(for: .milliseconds(40))
        try mouse(.leftMouseDragged, x: 430)
        try await Task.sleep(for: .milliseconds(40))
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(first.nativeView.frame.width, original + 40)
        try render(host, name: "focused-gap")
        XCTAssertNil(store.space.activeSplit?.sizing)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("workspace.json")), saved)
        try mouse(.leftMouseUp, x: 430)
        try await Task.sleep(for: .milliseconds(40))
        let sizing = try XCTUnwrap(store.space.activeSplit?.sizing)
        XCTAssertGreaterThan(sizing.primary, 0.5)
        let width = first.nativeView.frame.width
        let next = split.layout.dividers(in: host.bounds, sizing: sizing)[0].frame.midX
        try mouse(.leftMouseDown, x: next)
        try await Task.sleep(for: .milliseconds(40))
        try mouse(.leftMouseDragged, x: next + 50)
        try await Task.sleep(for: .milliseconds(40))
        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        NSApplication.shared.sendEvent(escape)
        try await Task.sleep(for: .milliseconds(40))
        try mouse(.leftMouseDragged, x: next + 80)
        try mouse(.leftMouseUp, x: next + 80)
        try await Task.sleep(for: .milliseconds(40))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(store.space.activeSplit?.sizing, sizing)
        XCTAssertEqual(first.nativeView.frame.width, width, accuracy: 0.5)
    }

    func testGridDragKeepsTheActiveHandleWhenNeighborsDisappearAndRestoresFourAtDefault() async throws {
        let (store, host, window, directory) = try fixture(.grid)
        defer {
            window.contentView = nil; window.close(); store.shutdown();
            try? FileManager.default.removeItem(at: directory)
        }
        window.makeKeyAndOrderFront(nil)
        window.becomeKey()
        NSApplication.shared.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(80))
        let split = try XCTUnwrap(store.space.activeSplit)
        let pages = store.pages
        func drag(_ id: SplitDivider.ID, by delta: CGFloat) async throws {
            let divider = try XCTUnwrap(
                split.layout.dividers(in: host.bounds, sizing: store.space.activeSplit?.sizing)
                    .first { $0.id == id })
            let start = CGPoint(
                x: divider.axis == .horizontal ? divider.frame.midX : 40,
                y: divider.axis == .vertical ? divider.frame.midY : 40)
            let before = store.space.activeSplit?.sizing
            for (type, translation) in [
                (NSEvent.EventType.leftMouseDown, CGFloat.zero), (.leftMouseDragged, delta),
                (.leftMouseUp, delta),
            ] {
                let target = CGPoint(
                    x: start.x + (divider.axis == .horizontal ? translation : 0),
                    y: start.y + (divider.axis == .vertical ? translation : 0))
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: host.convert(target, to: nil),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
                NSApplication.shared.sendEvent(event)
                try await Task.sleep(for: .milliseconds(30))
                host.layoutSubtreeIfNeeded()
                if type != .leftMouseUp { XCTAssertEqual(store.space.activeSplit?.sizing, before) }
            }
        }
        try await drag(.top, by: 70)
        XCTAssertEqual(store.space.activeSplit?.sizing?.gridAxis, .rows)
        XCTAssertEqual(split.layout.dividers(in: host.bounds, sizing: store.space.activeSplit?.sizing).count, 3)
        try await drag(.primary, by: 40)
        let heights = split.tabIDs.compactMap { store.pages[$0]?.nativeView.frame.height }
        XCTAssertEqual(heights[0], heights[1])
        XCTAssertEqual(heights[2], heights[3])
        XCTAssertGreaterThan(heights[0], heights[2])
        try await drag(.top, by: -70)
        XCTAssertNotNil(store.space.activeSplit?.sizing)
        try await drag(.primary, by: -40)
        XCTAssertNil(store.space.activeSplit?.sizing)
        XCTAssertEqual(split.layout.dividers(in: host.bounds).count, 4)
        for id in split.tabIDs { XCTAssertTrue(store.pages[id] === pages[id]) }
    }

    func testHandlesStayInGapsInLightAndDarkAtNormalAndNarrowSizes() async throws {
        for dark in [false, true] {
            let (store, host, window, directory) = try fixture(.grid, dark: dark)
            defer {
                window.contentView = nil; window.close(); store.shutdown();
                try? FileManager.default.removeItem(at: directory)
            }
            let split = try XCTUnwrap(store.space.activeSplit)
            for width in [720.0, 360.0] {
                host.setFrameSize(NSSize(width: width, height: 480))
                for mode in 0..<3 {
                    let sizing: SplitSizing? =
                        mode == 0
                        ? nil
                        : SplitSizing(primary: 0.4, secondary: 0.6, gridAxis: mode == 1 ? .rows : .columns)
                    XCTAssertTrue(store.resizeSplit(split.id, sizing: sizing))
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(80))
                    host.layoutSubtreeIfNeeded()
                    for divider in split.layout.dividers(in: host.bounds, sizing: sizing) {
                        for t in [0.1, 0.5, 0.9] {
                            let point = CGPoint(
                                x: divider.frame.minX + divider.frame.width * t,
                                y: divider.frame.minY + divider.frame.height * t)
                            let nativePoint = host.convert(point, to: host.superview)
                            let hit = try XCTUnwrap(host.hitTest(nativePoint))
                            XCTAssertFalse(
                                store.pages.values.contains { hit.isDescendant(of: $0.nativeView) },
                                "Mode \(mode), width \(width), point \(point), flipped \(host.isFlipped)")
                        }
                    }
                    try render(host, name: "\(dark ? "dark" : "light")-\(Int(width))-\(mode)")
                }
            }
        }
    }

    private func render(_ host: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["AVEN_SPLIT_RENDERS"] else { return }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let output = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
            to: output.appendingPathComponent(name + ".png"))
    }
}
