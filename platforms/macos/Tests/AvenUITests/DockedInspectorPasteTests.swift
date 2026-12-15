import AppKit
import AvenKit
import XCTest

@testable import AvenUI

@MainActor
final class DockedInspectorPasteTests: XCTestCase {
    private final class Editor: NSView {
        var senders = [NSMenuItem]()
        override var acceptsFirstResponder: Bool { true }

        @objc func paste(_ sender: NSMenuItem) {
            senders.append(sender)
        }
    }

    func testPasteTargetsOnlyTheFocusedInspectorEditor() async {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        app.setActivationPolicy(.prohibited)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
            app.setActivationPolicy(policy)
        }
        let host = NSView()
        let page = Editor()
        let inspector = NSView()
        let editor = Editor()
        let item = NSMenuItem(title: "Paste", action: #selector(Editor.paste(_:)), keyEquivalent: "v")
        window.contentView = host
        host.addSubview(page)
        inspector.addSubview(editor)
        func route() -> Bool {
            AvenWindowController.pasteInDockedInspector(item, host: host, window: window)
        }

        XCTAssertTrue(window.makeFirstResponder(page))
        XCTAssertFalse(route())
        host.addSubview(inspector, positioned: .below, relativeTo: page)
        XCTAssertFalse(route())
        XCTAssertTrue(window.makeFirstResponder(editor))
        XCTAssertTrue(route())
        XCTAssertEqual(editor.senders, [item])
        inspector.isHidden = true
        XCTAssertFalse(route())
        inspector.removeFromSuperview()
        XCTAssertFalse(route())
        XCTAssertEqual(editor.senders, [item])
        XCTAssertTrue(page.senders.isEmpty)
        XCTAssertFalse(window.isVisible)
    }
}
