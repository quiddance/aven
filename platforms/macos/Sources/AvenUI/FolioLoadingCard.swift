#if AVEN_FOLIO
    import AppKit
    import CAvenFolio

    // A presentation-only overlay. No media, document ID or history entry
    // exists until the drop actually succeeds.
    @MainActor final class FolioLoadingCard: NSView {
        private let center: CGPoint
        override var isFlipped: Bool { true }

        init(center: CGPoint) {
            self.center = center
            super.init(frame: CGRect(x: 0, y: 0, width: 368, height: 282))
            wantsLayer = true
            setAccessibilityElement(true)
            setAccessibilityRole(.progressIndicator)
            setAccessibilityLabel("Loading link preview")
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1
                pulse.toValue = 0.68
                pulse.duration = 0.85
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer?.add(pulse, forKey: "loading")
            }
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func position(in canvas: FolioMetalView) {
            var origin = [0.0, 0.0]
            var camera = [0.0, 0.0, 0.0]
            guard aven_folio_world(canvas.session.handle, &origin),
                aven_folio_navigation(canvas.session.handle, &camera)
            else { return }
            let scale = camera[0]
            frame = CGRect(
                x: (center.x - origin[0] - 184) * scale, y: (center.y - origin[1] - 141) * scale,
                width: 368 * scale, height: 282 * scale)
            bounds = CGRect(x: 0, y: 0, width: 368, height: 282)
        }

        override func draw(_ dirtyRect: NSRect) {
            let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
            NSColor.white.setFill()
            card.fill()
            card.addClip()
            NSColor(calibratedWhite: 0.93, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 368, height: 206).fill()
            NSColor(calibratedWhite: 0.86, alpha: 1).setFill()
            for rect in [CGRect(x: 18, y: 224, width: 212, height: 13), CGRect(x: 18, y: 248, width: 138, height: 10)] {
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            NSColor(calibratedWhite: 0.76, alpha: 1).setStroke()
            card.stroke()
        }
    }
#endif
