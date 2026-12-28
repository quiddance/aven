"""Run the actual macOS passive hover input handlers without AppKit windows."""

import subprocess
import tempfile
import unittest
from pathlib import Path


class HoverInputTests(unittest.TestCase):
    def test_escape_cancels_only_the_owners_gesture_and_preserves_key_routing(self):
        source = (Path(__file__).resolve().parents[1] / "Sources/AvenUI/LinkHoverPreview.swift").read_text()
        monitor = source[source.index("monitor = NSEvent.addLocalMonitorForEvents") : source.index("func setEnabled(")]
        self.assertIn(".keyDown", monitor)
        press = next(line for line in source.splitlines() if "private var expansionPress:" in line)
        handlers = source[
            source.index("    private func observeKeyDown(") : source.index("    private func canExpand(")
        ]
        fixture = (
            """
import Foundation
import CoreGraphics

class Window {
    var windowNumber = 1
    var isKeyWindow = true
    var attachedSheet: Window?
    var firstResponder: AnyObject?
}
final class AvenPopoverWindow: Window {
    class Region { var dismiss: (() -> Void)? = {} }
    var popoverRegion: Region?
}
class NSTextView { func hasMarkedText() -> Bool { true } }
class Application { var modalWindow: Window? }
let NSApp = Application()
struct NSEvent {
    enum Kind { case keyDown, mouseMoved, mouseEntered, mouseExited, flagsChanged,
                    leftMouseDown, leftMouseDragged, leftMouseUp, rightMouseDown }
    let window: Window
    var type = Kind.keyDown
    var keyCode = 53
    var isARepeat = false
    var windowNumber: Int { window.windowNumber }
    let locationInWindow = NSPoint.zero
    let modifierFlags = 1
}
class Store {
    var hoverPreviewPageID: UUID?
    var shortcutRecording = false
}
struct Preview { let id = UUID(); let page: Int? = 1 }
class Coordinator {
    var adopted: UUID?
    func expandHoverPreview(_ preview: Preview) { adopted = preview.id }
}
class Controller {
    let store = Store()
    var coordinator: Coordinator? = Coordinator()
    var pointer: NSPoint? = .zero
    var window: Window?
    var enabled = true
    var dwell: Int?
    var preview: Preview?
    func canExpand(_ flags: Int) -> Bool { preview != nil }
    func reset() { preview = nil; dwell = nil }
    func updatePointer(at point: NSPoint?, modifiers: Int) {}
"""
            + press
            + "\n"
            + handlers
            + """
}

let controller = Controller()
let owner = AvenPopoverWindow()
controller.window = owner
let escape = NSEvent(window: owner)
let down = NSEvent(window: owner, type: .leftMouseDown)
let up = NSEvent(window: owner, type: .leftMouseUp)
func retained(_ event: NSEvent) {
    precondition(!controller.handle(event) && controller.dwell != nil)
}
controller.dwell = 1
retained(NSEvent(window: Window()))
retained(NSEvent(window: owner, keyCode: 0))
retained(NSEvent(window: owner, isARepeat: true))
owner.isKeyWindow = false
retained(escape)
owner.isKeyWindow = true
owner.attachedSheet = Window()
retained(escape)
owner.attachedSheet = nil
NSApp.modalWindow = Window()
retained(escape)
NSApp.modalWindow = nil
owner.firstResponder = NSTextView()
retained(escape)
owner.firstResponder = nil
controller.store.shortcutRecording = true
retained(escape)
controller.store.shortcutRecording = false
owner.popoverRegion = AvenPopoverWindow.Region()
retained(escape)
owner.popoverRegion = nil
precondition(!controller.handle(escape) && controller.dwell == nil)
controller.preview = Preview()
precondition(controller.handle(down))
precondition(!controller.handle(escape) && controller.preview == nil)
let next = Preview()
controller.preview = next
precondition(controller.handle(up) && controller.coordinator?.adopted == nil)
precondition(controller.handle(down) && controller.handle(up))
precondition(controller.coordinator?.adopted == next.id)
"""
        )
        with tempfile.TemporaryDirectory(prefix="aven-hover-input-") as temporary:
            stage = Path(temporary)
            swift = stage / "main.swift"
            swift.write_text(fixture)
            executable = stage / "input"
            subprocess.run(
                ["swiftc", "-module-cache-path", str(stage / "cache"), str(swift), "-o", str(executable)], check=True
            )
            subprocess.run([executable], check=True)


if __name__ == "__main__":
    unittest.main()
