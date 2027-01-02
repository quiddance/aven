import AppKit
import AvenKit
import EidosHost
import SwiftUI
import XCTest

@testable import AvenUI

@_silgen_name("aven_find_presented_create") private func makeTestFind() -> OpaquePointer?

// Isolated guest only. The host and field editor are real. QuickViewTestPage
// records the page calls without launching Chromium.
final class BrowserFindTests: XCTestCase {
    @MainActor
    private func drain() async {
        for _ in 0..<4 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    @MainActor
    private func field(_ id: String, in view: NSView) -> NSTextField? {
        if view.accessibilityIdentifier() == id { return view as? NSTextField }
        for child in view.subviews {
            if let found = field(id, in: child) { return found }
        }
        return nil
    }

    @MainActor
    func testBrowserBinding() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AVEN_FIND_GUEST"] == "1")
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let board = NSPasteboard.withUniqueName()
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
            pasteboard: board, monitorDownloadFiles: false)
        defer {
            store.shutdown()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        store.navigate("https://example.test/find")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        store.pages[id] = page
        store.findQuery = "seed"
        store.performCommand(.find)

        let registry = try FindTemplates.registry()
        let host = EidosHost(application: try XCTUnwrap(makeTestFind()), registry: registry)
        let frame = CGRect(x: 0, y: 0, width: 360, height: 40)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host.root
        let binding = MacFindBinding(store: store)
        defer {
            binding.retire()
            host.close()
            window.close()
        }
        var failed = false
        binding.failed = { failed = true }
        host.lifecycle(0)
        binding.attach(host: host)
        host.resize(frame.size)
        window.makeKeyAndOrderFront(nil)
        await drain()
        let send = try XCTUnwrap(host.onIntent)
        let query = try XCTUnwrap(field("find.query", in: host.root))
        let count = try XCTUnwrap(field("find.count", in: host.root))
        let deadline = ContinuousClock.now + .seconds(3)
        while query.currentEditor() == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let editor = try XCTUnwrap(query.currentEditor() as? NSTextView)
        XCTAssertEqual(query.stringValue, "seed")
        XCTAssertEqual(page.findRequests.count, 1)
        page.findMatchCount = 3
        binding.refresh()
        XCTAssertEqual(count.stringValue, "0 of 3")
        page.findActiveMatch = 1
        binding.refresh()
        XCTAssertEqual(count.stringValue, "1 of 3")
        XCTAssertEqual(count.cell?.accessibilityLabel(), "Match 1 of 3")
        XCTAssertEqual(page.findRequests.count, 1)

        for packet in [
            #"{"generation":1,"action":"find.close","edit":"bad"}"#,
            #"{"generation":1,"query_revision":2,"edit":"bad","action":"find.next"}"#,
            #"{"generation":1,"query_revision":2,"edit":"bad","edit":"bad"}"#,
            #"{"generation":1,"query_revision":1,"submit":{"shift":false,"control":false,"command":false,"alt":false,"extra":true}}"#,
        ] {
            send(Data(packet.utf8))
        }
        await drain()
        XCTAssertTrue(store.findPresented)
        XCTAssertEqual(store.findQuery, "seed")
        XCTAssertEqual(page.findRequests.count, 1)

        let next = Data(#"{"generation":1,"query_revision":1,"action":"find.next"}"#.utf8)
        send(next)
        await drain()
        XCTAssertEqual(page.findRequests.count, 2)
        XCTAssertEqual(page.findRequests.last?.2, true)
        send(next)
        editor.insertText("a", replacementRange: NSRange(location: 0, length: 4))
        editor.insertText("b", replacementRange: NSRange(location: 1, length: 0))
        binding.refresh()
        await drain()
        XCTAssertFalse(failed)
        XCTAssertEqual(page.findRequests.map { $0.0 }, ["seed", "seed", "a", "ab"])
        XCTAssertEqual(store.findQuery, "ab")
        XCTAssertTrue(query.currentEditor() === editor)

        let close = Data(#"{"generation":1,"action":"find.close"}"#.utf8)
        store.findQuery = "external"
        send(close)
        await drain()
        XCTAssertEqual(query.stringValue, "external")
        XCTAssertTrue(store.findPresented)
        let second = Data(#"{"generation":2,"action":"find.close"}"#.utf8)
        let caret = NSRange(location: 2, length: 0)
        editor.setSelectedRange(caret)
        page.profileDocument = "new-document"
        send(second)
        binding.refresh()
        await drain()
        XCTAssertEqual(editor.selectedRange(), caret)
        send(second)
        XCTAssertTrue(store.findPresented)
        store.dismissFind()
        store.performCommand(.find)
        send(Data(#"{"generation":3,"action":"find.close"}"#.utf8))
        await drain()
        XCTAssertTrue(store.findPresented)
        XCTAssertFalse(failed)
        let before = page.findRequests.count
        let stops = page.stoppedFind
        send(Data(#"{"generation":4,"query_revision":2,"error":"edit-undelivered"}"#.utf8))
        XCTAssertTrue(failed)
        XCTAssertNil(host.onIntent)
        send(Data(#"{"generation":4,"action":"find.close"}"#.utf8))
        XCTAssertTrue(store.findPresented)
        XCTAssertEqual(store.findQuery, "")
        XCTAssertEqual(page.stoppedFind, stops + 1)
        XCTAssertEqual(page.findRequests.count, before)
    }
}

extension BrowserFindTests {
    @MainActor
    private final class Projection {
        var input: EidosProjectedInput?

        func presented(_ field: EidosProjectedInput?) {
            if field == nil { XCTFail("The guest mounted PageFindBar instead of shared Find") }
            input = field
        }
    }

    private struct PanelFixture: View {
        @ObservedObject var store: AvenStore
        let projection: Projection

        var body: some View {
            Color.clear.overlay(alignment: .topTrailing) {
                if store.findPresented {
                    MacFindPanel(store: store, onPresentation: projection.presented)
                }
            }
        }
    }

    @MainActor
    func testBrowserPanel() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AVEN_FIND_GUEST"] == "1")
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        defer { app.setActivationPolicy(policy) }
        XCTAssertTrue(app.setActivationPolicy(.regular))
        // The standalone XCTest agent runs the main queue without NSApplication.run().
        // Dispatch AppKit activation and window events as the browser would.
        if !app.isRunning { app.finishLaunching() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let board = NSPasteboard.withUniqueName()
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
            pasteboard: board, monitorDownloadFiles: false)
        defer {
            store.shutdown()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        store.navigate("https://example.test/find")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        page.url = store.selectedTab?.url
        store.pages[id] = page
        store.pageDidChange(page.identifier)
        store.findQuery = "seed"
        store.performCommand(.find)

        let frame = CGRect(x: 0, y: 0, width: 520, height: 160)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        let projection = Projection()
        let root = NSHostingView(rootView: PanelFixture(store: store, projection: projection))
        window.isReleasedWhenClosed = false
        window.contentView = root
        root.frame = frame
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        defer {
            window.contentView = nil
            window.close()
        }

        func settle(until ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !ready() && ContinuousClock.now < deadline {
                for _ in 0..<32 {
                    guard
                        let event = app.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true)
                    else { break }
                    app.sendEvent(event)
                }
                app.updateWindows()
                try await Task.sleep(for: .milliseconds(10))
            }
            await drain()
        }

        func button(_ name: String, in view: NSView) -> NSButton? {
            if view.accessibilityIdentifier() == name { return view as? NSButton }
            for child in view.subviews {
                if let found = button(name, in: child) { return found }
            }
            return nil
        }

        func click(_ name: String) throws {
            let control = try XCTUnwrap(button(name, in: root))
            let center = CGPoint(x: control.bounds.midX, y: control.bounds.midY)
            let location = control.convert(center, to: nil)
            let parent = try XCTUnwrap(root.superview)
            let hit = try XCTUnwrap(root.hitTest(parent.convert(location, from: nil)))
            guard window.isKeyWindow, control.window === window, control.isEnabled,
                hit === control || hit.isDescendant(of: control)
            else { return XCTFail("Cannot click \(name), hit \(hit)") }
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                        pressure: type == .leftMouseDown ? 1 : 0))
            }
            // NSButton tracks synchronously inside mouseDown.
            let down = try event(.leftMouseDown)
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            window.sendEvent(down)
        }

        try await settle {
            app.isActive && window.isKeyWindow && projection.input?.activeSelection != nil
        }
        XCTAssertTrue(app.isActive, "Guest XCTest application did not activate")
        XCTAssertTrue(window.isKeyWindow, "Guest window did not become key")
        let input = try XCTUnwrap(projection.input)
        XCTAssertTrue(input.isAligned)
        let query = try XCTUnwrap(field("find.query", in: root))
        let count = try XCTUnwrap(field("find.count", in: root))
        let editor = try XCTUnwrap(query.currentEditor() as? NSTextView)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.string, "seed")
        XCTAssertEqual(input.activeSelection, NSRange(location: 0, length: 4))
        editor.insertText("page", replacementRange: NSRange(location: 0, length: 4))
        try await settle { store.findQuery == "page" }
        XCTAssertEqual(store.findQuery, "page")
        XCTAssertTrue(query.currentEditor() === editor)
        XCTAssertEqual(page.findRequests.map { $0.0 }, ["seed", "page"])
        let caret = NSRange(location: 2, length: 0)
        editor.setSelectedRange(caret)
        // Deliver separate page notifications through the same SwiftUI panel, without
        // calling binding.refresh() or replacing the active field editor.
        page.findMatchCount = 3
        store.pageDidChange(page.identifier)
        try await settle { count.stringValue == "0 of 3" && input.activeSelection == caret }
        XCTAssertEqual(count.stringValue, "0 of 3")
        XCTAssertEqual(input.activeSelection, caret)
        page.findActiveMatch = 2
        store.pageDidChange(page.identifier)
        try await settle { count.stringValue == "2 of 3" && input.activeSelection == caret }
        XCTAssertTrue(field("find.count", in: root) === count)
        XCTAssertFalse(count.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(count.stringValue, "2 of 3")
        XCTAssertEqual(count.cell?.accessibilityLabel(), "Match 2 of 3")
        XCTAssertTrue(query.currentEditor() === editor)
        XCTAssertEqual(input.activeSelection, caret)
        XCTAssertEqual(page.findRequests.map { $0.0 }, ["seed", "page"])
        page.profileDocument = "new-document"
        store.pageDidChange(page.identifier)
        try await Task.sleep(for: .milliseconds(100))
        await drain()
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), caret)
        try click("find.next")
        try await settle { page.findRequests.count == 3 }
        XCTAssertEqual(page.findRequests.map { $0.0 }, ["seed", "page", "page"])
        XCTAssertEqual(page.findRequests.last?.1, true)
        XCTAssertEqual(page.findRequests.last?.2, true)
        try click("find.previous")
        try await settle { page.findRequests.count == 4 }
        XCTAssertEqual(page.findRequests.map { $0.0 }, ["seed", "page", "page", "page"])
        XCTAssertEqual(page.findRequests.last?.1, false)
        XCTAssertEqual(page.findRequests.last?.2, true)

        let stopped = page.stoppedFind
        var focused = false
        page.onFocus = { focused = true }
        try click("find.close")
        try await settle { !store.findPresented && field("find.query", in: root) == nil }
        XCTAssertFalse(store.findPresented)
        XCTAssertEqual(page.stoppedFind, stopped + 1)
        XCTAssertTrue(focused)
        XCTAssertNil(field("find.query", in: root))
        XCTAssertNil(field("find.count", in: root))
        XCTAssertFalse(input.isAligned)
        for id in ["find.next", "find.previous", "find.close"] {
            XCTAssertNil(button(id, in: root))
        }
    }
}
