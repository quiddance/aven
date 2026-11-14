import AvenBrowser
import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class CommandBarInputTests: XCTestCase {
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
            commands.append(NSStringFromSelector($0))
            return NSStringFromSelector($0) == "insertTab:"
        }
        let coordinator = input.makeCoordinator()
        let field = NSTextField()
        let editor = NSTextView()
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: NSSelectorFromString("insertTab:")))
        XCTAssertFalse(
            coordinator.control(field, textView: editor, doCommandBy: NSSelectorFromString("deleteBackward:")))
        XCTAssertEqual(commands, ["insertTab:", "deleteBackward:"])
        field.stringValue = "cats & dogs"
        coordinator.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(query, "cats & dogs")
        editor.setMarkedText(
            "に", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(
            coordinator.control(field, textView: editor, doCommandBy: NSSelectorFromString("insertNewline:")))
        XCTAssertEqual(commands.count, 2)
    }
}
