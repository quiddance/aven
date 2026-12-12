import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class CommandBarInputTests: XCTestCase {
    @MainActor
    func testOverflowStaysOnOneLineAndScrollsHorizontallyWithoutScrollbars() async throws {
        var query = ""
        let input = CommandBarInput(text: Binding(get: { query }, set: { query = $0 }), placeholder: "Search") { _, _ in
            false
        }
        let host = NSHostingView(rootView: input.frame(width: 220, height: 32))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 32),
            styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let field = try XCTUnwrap(descendants(host).compactMap { $0 as? NSTextField }.first)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let layout = try XCTUnwrap(editor.layoutManager), container = try XCTUnwrap(editor.textContainer)
        for text in [
            String(repeating: "a long search query ", count: 12),
            "https://example.test/" + String(repeating: "long-path/", count: 30),
        ] {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            layout.ensureLayout(for: container)
            var lines = 0
            layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) {
                _, _, _, _, _ in lines += 1
            }
            XCTAssertEqual(lines, 1, "Overflow must scroll instead of wrapping")
            XCTAssertEqual(query, text)
            editor.scrollRangeToVisible(NSRange(location: editor.string.utf16.count, length: 0))
            XCTAssertGreaterThan(editor.visibleRect.minX, field.bounds.width)
            XCTAssertFalse(editor.enclosingScrollView?.hasHorizontalScroller ?? false)
            XCTAssertFalse(editor.enclosingScrollView?.hasVerticalScroller ?? false)
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollRangeToVisible(editor.selectedRange())
            let firstGlyph = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: container)
                .offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
            XCTAssertTrue(
                editor.visibleRect.intersects(firstGlyph), "Moving to the start must reveal the first character")
        }
    }

    @MainActor
    func testProviderBadgeAveragesVisiblePixelsAndIgnoresTransparency() throws {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 16).fill()
        NSColor.blue.setFill()
        NSRect(x: 8, y: 0, width: 8, height: 16).fill()
        image.unlockFocus()
        let color = try XCTUnwrap(SearchProviderBadge.averageColor(image))
        XCTAssertEqual(color.redComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(color.blueComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(color.greenComponent, 0, accuracy: 0.02)
        let transparent = NSImage(size: NSSize(width: 16, height: 16))
        transparent.lockFocus()
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: 16, height: 16).fill(using: .copy)
        transparent.unlockFocus()
        XCTAssertNil(SearchProviderBadge.averageColor(transparent))
    }

    @MainActor
    func testNativeInputDispatchesTabAndPreservesTextEditing() {
        var query = "YouTube"
        var commands = [String]()
        let input = CommandBarInput(text: Binding(get: { query }, set: { query = $0 }), placeholder: "Search") {
            selector, _ in
            commands.append(NSStringFromSelector(selector))
            return NSStringFromSelector(selector) == "insertTab:"
        }
        let coordinator = input.makeCoordinator()
        let field = NSTextField()
        let editor = NSTextView()
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: NSSelectorFromString("insertTab:")))
        XCTAssertFalse(
            coordinator.control(field, textView: editor, doCommandBy: NSSelectorFromString("deleteBackward:")))
        XCTAssertFalse(
            coordinator.control(
                field, textView: editor, doCommandBy: NSSelectorFromString("insertNewlineIgnoringFieldEditor:")))
        XCTAssertEqual(commands, ["insertTab:", "deleteBackward:", "insertNewlineIgnoringFieldEditor:"])
        field.stringValue = "cats & dogs"
        coordinator.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(query, "cats & dogs")
        editor.setMarkedText(
            "に", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(
            coordinator.control(field, textView: editor, doCommandBy: NSSelectorFromString("insertNewline:")))
        XCTAssertEqual(commands.count, 3)
    }
}
