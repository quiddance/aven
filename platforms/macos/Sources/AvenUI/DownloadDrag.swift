import AppKit
import AvenKit
import SwiftUI
import UniformTypeIdentifiers

struct DownloadDragLabel: View {
    let name: String
    let type: UTType

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(for: type)).resizable().frame(width: 24, height: 24)
            Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.background, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12)))
        .frame(maxWidth: 260, alignment: .leading)
    }
}

@MainActor
final class DownloadFileDrag: NSObject, NSDraggingSource, NSPasteboardItemDataProvider {
    private let resolve: () -> URL?

    init(resolve: @escaping () -> URL?) {
        self.resolve = resolve
    }

    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func writer() -> NSPasteboardItem? {
        guard resolve() != nil else { return nil }
        let item = NSPasteboardItem()
        return item.setDataProvider(self, forTypes: [.fileURL]) ? item : nil
    }

    // The drawer may have closed and the profile or file may have changed since mouse-down.
    nonisolated func pasteboard(
        _ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType
    ) {
        guard type == .fileURL, Thread.isMainThread else { return }
        let value = MainActor.assumeIsolated { resolve()?.absoluteString }
        if let value { item.setString(value, forType: type) }
    }
}

struct DownloadDragTarget: NSViewRepresentable {
    let store: AvenStore
    let row: DownloadRecord
    let compact: Bool
    let scheme: ColorScheme
    let click: (Int) -> Void

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: Target, context: Context) { view.target = self }

    final class Target: NSView {
        var target: DownloadDragTarget? {
            didSet {
                if oldValue?.row != target?.row || oldValue?.store !== target?.store
                    || oldValue?.compact != target?.compact
                {
                    press = nil
                    lastClick = nil
                }
            }
        }
        private var press: NSPoint?
        private var lastClick: TimeInterval?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.type == .leftMouseDown,
                !event.modifierFlags.contains(.control)
            else { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount != 2 || press != nil { lastClick = nil }
            press = event.locationInWindow
        }

        override func mouseUp(with event: NSEvent) {
            let accepted = press != nil && visibleRect.contains(convert(event.locationInWindow, from: nil))
            press = nil
            let previous = lastClick
            lastClick = nil
            guard accepted else { return }
            // AppKit counts clicks at a location, even when a refresh put a different row there.
            if event.clickCount == 2, let previous, event.timestamp - previous <= NSEvent.doubleClickInterval {
                target?.click(2)
            } else {
                if event.clickCount == 1 { lastClick = event.timestamp }
                target?.click(1)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            let point = event.locationInWindow
            guard let press, hypot(point.x - press.x, point.y - press.y) >= 4 else { return }
            self.press = nil
            lastClick = nil
            guard let target, let host = window?.contentView else { return }
            let store = target.store, row = target.row, compact = target.compact
            let source = DownloadFileDrag { [weak store] in store?.verifiedDownloadURL(row, recentOnly: compact) }
            guard let writer = source.writer() else {
                store.downloads.reconcileFiles()
                return
            }
            let label = DownloadDragLabel(name: row.name, type: row.fileType ?? .data)
                .environment(\.colorScheme, target.scheme)
            let renderer = ImageRenderer(content: label)
            renderer.scale = host.window?.backingScaleFactor ?? 1
            guard let image = renderer.nsImage else { return }
            let item = NSDraggingItem(pasteboardWriter: writer)
            let cursor = host.convert(point, from: nil)
            let origin = NSPoint(x: cursor.x - 22, y: cursor.y - image.size.height / 2)
            item.setDraggingFrame(NSRect(origin: origin, size: image.size), contents: image)
            // The recent-downloads popup can disappear while the drag is active.
            let session = host.beginDraggingSession(with: [item], event: event, source: source)
            session.animatesToStartingPositionsOnCancelOrFail = false
        }
    }
}
