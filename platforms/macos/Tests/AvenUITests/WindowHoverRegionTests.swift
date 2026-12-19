import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class WindowHoverRegionTests: XCTestCase {
    @MainActor
    func testTrackingTransitionsUseTheEventPositionInsteadOfResamplingThePhysicalCursor() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: CGRect(x: 100, y: 100, width: 400, height: 400),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = WindowHoverRegion.HoverView(frame: CGRect(x: 0, y: 368, width: 400, height: 32))
        view.region = .topPanel(revealed: true)
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(view)
        var values = [Bool]()
        view.changed = { values.append($0) }
        defer { view.stop(); window.contentView = nil; window.close() }
        func event(y: CGFloat) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: .mouseMoved, location: CGPoint(x: 100, y: y), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        }
        view.mouseEntered(with: try event(y: 380))
        XCTAssertEqual(values.last, true)
        view.mouseExited(with: try event(y: 200))
        XCTAssertEqual(values.last, false)
    }

    @MainActor
    func testStandaloneButtonsDrawTheirNativeRolloverWithoutChangingPressedState() throws {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 400, height: 400)
        let window = AvenBrowserWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        let host = WindowControlsView(frame: bounds)
        window.contentView = host
        let buttons = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
            try XCTUnwrap(window.standardWindowButton($0))
        }
        let selector = NSSelectorFromString("_bezelInteractionState")
        try XCTSkipUnless(buttons.allSatisfy { $0.cell?.responds(to: selector) == true })
        buttons.forEach { host.addSubview($0) }
        func states() -> [Int?] { buttons.map { $0.cell?.value(forKey: "_bezelInteractionState") as? Int } }

        XCTAssertEqual(states(), [0, 0, 0])
        host.setHovered(true)
        XCTAssertEqual(states(), [4, 4, 4])
        buttons[0].isHighlighted = true
        XCTAssertEqual(states(), [2, 4, 4])
        buttons[0].isHighlighted = false
        host.setHovered(false)
        XCTAssertEqual(states(), [0, 0, 0])
    }

    @MainActor
    func testWindowDragHandsOffTheOriginalPressOnlyAfterMovementAtTheTop() throws {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 400, height: 400)
        let window = DragProbeWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = NSView(frame: bounds)

        func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        let down = try mouse(.leftMouseDown, x: 100, y: 390)
        window.sendEvent(down)
        window.sendEvent(try mouse(.leftMouseDragged, x: 103, y: 390))
        XCTAssertNil(window.dragEvent)
        window.sendEvent(try mouse(.leftMouseDragged, x: 106, y: 390))
        XCTAssertTrue(window.dragEvent === down)

        window.dragEvent = nil
        window.sendEvent(try mouse(.leftMouseDown, x: 100, y: 200))
        window.sendEvent(try mouse(.leftMouseDragged, x: 120, y: 200))
        XCTAssertNil(window.dragEvent)

        let control = NSControl(frame: NSRect(x: 80, y: 360, width: 100, height: 40))
        window.contentView?.addSubview(control)
        window.sendEvent(try mouse(.leftMouseDown, x: 100, y: 390))
        window.sendEvent(try mouse(.leftMouseDragged, x: 120, y: 390))
        XCTAssertNil(window.dragEvent, "A control near the top must receive its drag instead of moving the window")
    }

    @MainActor
    func testTopPanelRevealsOnlyAtTheTopAndRemainsOpenOverItsControls() {
        let frame = NSRect(x: 100, y: 200, width: 1000, height: 32)
        for revealed in [false, true] {
            XCTAssertTrue(
                WindowHoverRegion.HoverView.contains(
                    NSPoint(x: 150, y: 230), frame: frame, region: .topPanel(revealed: revealed)))
            XCTAssertFalse(
                WindowHoverRegion.HoverView.contains(
                    NSPoint(x: 150, y: 190), frame: frame, region: .topPanel(revealed: revealed)))
            XCTAssertFalse(
                WindowHoverRegion.HoverView.contains(
                    NSPoint(x: 90, y: 230), frame: frame, region: .topPanel(revealed: revealed)))
            XCTAssertEqual(
                WindowHoverRegion.HoverView.contains(
                    NSPoint(x: 120, y: 220), frame: frame, region: .topPanel(revealed: revealed)), revealed)
        }
    }

    @MainActor
    func testOutsideClickDismissesSpaceEditorWithoutStartingAWindowDrag() throws {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 400, height: 400)
        let window = DragProbeWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: bounds)
        window.contentView = host
        let editor = AvenPopoverRegion.RegionView(frame: NSRect(x: 130, y: 12, width: 200, height: 250))
        var dismissals = 0
        editor.dismiss = {
            dismissals += 1; editor.dismiss = nil
        }
        host.addSubview(editor)

        func send(_ type: NSEvent.EventType, x: CGFloat) throws {
            window.sendEvent(
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: x, y: 390), modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        try send(.leftMouseDown, x: 60)
        try send(.leftMouseDragged, x: 80)
        try send(.leftMouseUp, x: 80)
        XCTAssertEqual(dismissals, 1)
        XCTAssertNil(window.dragEvent)
        try send(.leftMouseDown, x: 60)
        try send(.leftMouseDragged, x: 80)
        XCTAssertNotNil(window.dragEvent)
    }

    @MainActor
    func testHiddenSidebarTracksBeyondBothWindowEdges() async throws {
        func tracker(in view: NSView) -> WindowHoverRegion.HoverView? {
            if let view = view as? WindowHoverRegion.HoverView, case .sidebar = view.region { return view }
            return view.subviews.lazy.compactMap { tracker(in: $0) }.first
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.toggleSidebar()
        let bounds = NSRect(x: 100, y: 100, width: 800, height: 600)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AvenView(store: store))
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func waitForSidebar(revealed: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if store.sidebarRevealed == revealed, let current = tracker(in: host),
                    case .sidebar(let side) = current.region, side == store.sidebarPosition,
                    (revealed ? current.bounds.width > 8 : abs(current.bounds.width - 8) <= 1)
                {
                    return
                }
                try await Task.sleep(for: .milliseconds(16))
            }
            XCTFail("Sidebar failed to reach revealed=\(revealed) on \(store.sidebarPosition)")
        }

        for position in [SidebarPosition.left, .right] {
            store.setSidebarPosition(position)
            try await waitForSidebar(revealed: false)
            let view = try XCTUnwrap(tracker(in: host), "The collapsed sidebar must already track the pointer")
            let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
            let windowEdge = position == .left ? window.frame.minX : window.frame.maxX
            let stripEdge = position == .left ? frame.minX : frame.maxX
            XCTAssertEqual(stripEdge, windowEdge, accuracy: 1)
            XCTAssertEqual(frame.width, 8, accuracy: 1)
            XCTAssertGreaterThan(frame.height, 500)

            view.stop()
            let direction: CGFloat = position == .left ? -1 : 1
            view.sample(at: NSPoint(x: windowEdge + direction * 16, y: frame.midY))
            try await waitForSidebar(revealed: true)
            XCTAssertTrue(store.sidebarRevealed)
            let expanded = try XCTUnwrap(tracker(in: host))
            expanded.stop()
            expanded.sample(at: NSPoint(x: windowEdge + direction * 30, y: frame.midY))
            try await waitForSidebar(revealed: false)
            XCTAssertFalse(store.sidebarRevealed)
        }
    }

    @MainActor
    func testSidebarCorridorsRemainOutsideTheirOwnWindowEdge() {
        let frame = NSRect(x: 100, y: 100, width: 326, height: 600)
        XCTAssertTrue(
            WindowHoverRegion.HoverView.contains(
                NSPoint(x: 88, y: 300), frame: frame, region: .sidebar(.left)))
        XCTAssertFalse(
            WindowHoverRegion.HoverView.contains(
                NSPoint(x: 70, y: 300), frame: frame, region: .sidebar(.left)))
        XCTAssertFalse(
            WindowHoverRegion.HoverView.contains(
                NSPoint(x: 440, y: 300), frame: frame, region: .sidebar(.left)))
        XCTAssertTrue(
            WindowHoverRegion.HoverView.contains(
                NSPoint(x: 440, y: 300), frame: frame, region: .sidebar(.right)))
        XCTAssertFalse(
            WindowHoverRegion.HoverView.contains(
                NSPoint(x: 88, y: 300), frame: frame, region: .sidebar(.right)))
    }
}

private final class DragProbeWindow: AvenBrowserWindow {
    var dragEvent: NSEvent?

    override func performDrag(with event: NSEvent) { dragEvent = event }
}
