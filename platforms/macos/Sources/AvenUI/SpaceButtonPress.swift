import AppKit
import SwiftUI

/// Leave keyboard activation, accessibility and the context menu with the
/// SwiftUI button. Only the primary press belongs to this overlay.
struct SpaceButtonPress: NSViewRepresentable {
    let select: () -> Void
    @Environment(\.isEnabled) private var enabled

    func makeNSView(context: Context) -> PressView {
        let view = PressView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 7
        return view
    }

    func updateNSView(_ view: PressView, context: Context) {
        view.select = enabled ? select : nil
    }

    final class PressView: NSView {
        var select: (() -> Void)?

        static func handles(_ event: NSEvent) -> Bool {
            event.type == .leftMouseDown && !event.modifierFlags.contains(.control)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard select != nil else { return nil }
            if let event = NSApp.currentEvent, !Self.handles(event) { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            guard Self.handles(event), let window, event.window === window else { return }
            // Show feedback before selecting the Space triggers window layout.
            // The layer removes the highlight without waiting for a SwiftUI update.
            let feedback = CABasicAnimation(keyPath: "backgroundColor")
            feedback.fromValue = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            feedback.toValue = NSColor.clear.cgColor
            feedback.duration = 0.14
            layer?.add(feedback, forKey: "spacePress")
            CATransaction.flush()
            select?()
        }
    }
}
