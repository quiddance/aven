#if os(iOS)
    import SwiftUI

    @MainActor
    final class TouchDragTracking {
        private weak var window: UIWindow?
        private var point: CGPoint?
        private var anchors = NSHashTable<TouchDragScrollAnchor>.weakObjects()
        private var timer: Timer?

        func register(_ anchor: TouchDragScrollAnchor) { anchors.add(anchor) }
        func unregister(_ anchor: TouchDragScrollAnchor) { anchors.remove(anchor) }

        func move(to location: CGPoint, in window: UIWindow) {
            point = location
            self.window = window
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scroll() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        func stop() {
            timer?.invalidate()
            timer = nil
            point = nil
            window = nil
        }

        private func scroll() {
            guard let window, let point else { stop(); return }
            for anchor in anchors.allObjects where anchor.window === window {
                anchor.scroll(toward: point, in: window)
            }
        }
    }

    struct TouchDragScrollRegistration: UIViewRepresentable {
        let axis: Axis
        let tracking: TouchDragTracking

        func makeUIView(context: Context) -> TouchDragScrollAnchor {
            TouchDragScrollAnchor(axis: axis, tracking: tracking)
        }

        func updateUIView(_ view: TouchDragScrollAnchor, context: Context) {}
    }

    final class TouchDragScrollAnchor: UIView {
        private let axis: Axis
        private let tracking: TouchDragTracking

        init(axis: Axis, tracking: TouchDragTracking) {
            self.axis = axis
            self.tracking = tracking
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { tracking.unregister(self) } else { tracking.register(self) }
        }

        func scroll(toward point: CGPoint, in window: UIWindow) {
            var enclosing = superview
            while let ancestor = enclosing, !(ancestor is UIScrollView) { enclosing = ancestor.superview }
            guard let scroll = enclosing as? UIScrollView else { return }
            var rect = scroll.convert(scroll.bounds, to: window).intersection(window.bounds)
            var parent = scroll.superview
            while let ancestor = parent {
                if ancestor.clipsToBounds {
                    rect = rect.intersection(ancestor.convert(ancestor.bounds, to: window))
                }
                parent = ancestor.superview
            }
            guard !rect.isEmpty, rect.contains(point) else { return }
            let location = axis == .vertical ? point.y - rect.minY : point.x - rect.minX
            let size = axis == .vertical ? rect.height : rect.width
            let edge = min(50, size / 4)
            guard edge > 0 else { return }
            let speed: CGFloat
            if location < edge {
                speed = -8 * (1 - location / edge)
            } else if location > size - edge {
                speed = 8 * (1 - (size - location) / edge)
            } else {
                return
            }
            let inset = scroll.adjustedContentInset
            var offset = scroll.contentOffset
            if axis == .vertical {
                offset.y = max(
                    -inset.top, min(offset.y + speed, scroll.contentSize.height - scroll.bounds.height + inset.bottom))
            } else {
                offset.x = max(
                    -inset.left, min(offset.x + speed, scroll.contentSize.width - scroll.bounds.width + inset.right))
            }
            if offset != scroll.contentOffset { scroll.setContentOffset(offset, animated: false) }
        }
    }
#endif
