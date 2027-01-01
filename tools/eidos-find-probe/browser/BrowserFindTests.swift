import AppKit
import AvenKit
import EidosHost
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
