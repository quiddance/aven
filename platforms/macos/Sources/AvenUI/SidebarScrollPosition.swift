import AppKit
import SwiftUI

/// Owned by the browser window. Scrolling never publishes changes to the tab rows.
@MainActor
final class SidebarScrollPositions {
    private var offsets: [UUID: CGFloat] = [:]

    subscript(space: UUID) -> CGFloat {
        get { offsets[space] ?? 0 }
        set { offsets[space] = newValue > 0 ? newValue : nil }
    }
}

/// Read the clip view only when the sidebar leaves the window. Restore once
/// after the new list has measured its rows and the extra room below them.
struct SidebarScrollPosition: NSViewRepresentable {
    let positions: SidebarScrollPositions
    let space: UUID

    func makeNSView(context: Context) -> Marker {
        Marker(positions: positions, space: space)
    }

    func updateNSView(_ view: Marker, context: Context) {}

    final class Marker: NSView {
        private let positions: SidebarScrollPositions
        private let space: UUID
        private var restored = false

        init(positions: SidebarScrollPositions, space: UUID) {
            self.positions = positions
            self.space = space
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            guard !restored, let scroll = enclosingScrollView, let document = scroll.documentView,
                scroll.contentView.bounds.height > 0
            else { return }
            restored = true
            let clip = scroll.contentView
            let y = min(positions[space], max(0, document.frame.height - clip.bounds.height))
            guard y > 0 else { return }
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, restored, let scroll = enclosingScrollView {
                positions[space] = scroll.contentView.bounds.minY
                restored = false
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

/// A lazy folder can be completely unmounted. Its pins still have fixed positions
/// in the projected section, so jumping to one never depends on finding its view.
@MainActor
final class SidebarPinTarget {
    static let pitch: CGFloat = 40
    static let height: CGFloat = 37
    private weak var marker: NSView?

    struct Origin: NSViewRepresentable {
        let target: SidebarPinTarget

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            target.marker = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) { target.marker = view }
    }

    func reveal(index: Int, edge: VerticalEdge, animated: Bool) {
        guard let marker, let scroll = marker.enclosingScrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let top = marker.convert(marker.bounds, to: document).minY + CGFloat(index) * Self.pitch
        let y = edge == .top ? top : top + Self.height - clip.bounds.height
        let limit = max(0, document.frame.height - clip.bounds.height)
        let point = CGPoint(x: clip.bounds.minX, y: min(limit, max(0, y)))
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(point)
            }
        } else {
            clip.scroll(to: point)
            scroll.reflectScrolledClipView(clip)
        }
    }
}
