import AppKit
import AvenBrowser
import AvenKit
import SwiftUI

typealias AvenButtonStyle = AvenBrowser.AvenButtonStyle
typealias SidebarHover = AvenBrowser.SidebarHover

extension AvenStore {
    var sidebarDeveloperTabID: UUID? {
        librarySection == nil && developerMode ? selectedTab?.id : nil
    }
}

struct SidebarDeveloperStripes: View {
    let radius: CGFloat

    var body: some View {
        Canvas { context, size in
            var stripes = Path()
            for x in stride(from: -size.height, to: size.width, by: 11) {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            context.stroke(stripes, with: .color(.primary.opacity(0.08)), lineWidth: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct WindowHoverRegion: NSViewRepresentable {
    enum Region { case sidebar(SidebarPosition), topPanel(revealed: Bool) }
    let region: Region
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> HoverView { HoverView() }
    func updateNSView(_ view: HoverView, context: Context) {
        view.region = region; view.changed = changed; view.refresh()
    }
    static func dismantleNSView(_ view: HoverView, coordinator: ()) { view.stop() }

    final class HoverView: NSView {
        var region: Region = .sidebar(.left)
        var changed: ((Bool) -> Void)?
        private var local: Any?
        private var global: Any?
        private var inside: Bool?
        private lazy var sidebarTracking = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self,
            userInfo: nil)

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if case .sidebar = region, !trackingAreas.contains(sidebarTracking) { addTrackingArea(sidebarTracking) }
        }
        override func mouseEntered(with event: NSEvent) { sample() }
        override func mouseExited(with event: NSEvent) { sample() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window, !window.ignoresMouseEvents else { return }
            local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                self?.sample(); return event
            }
            global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                self?.sample()
            }
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyWindowChanged), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyWindowChanged), name: NSWindow.didResignKeyNotification, object: window)
        }
        static func contains(_ point: NSPoint, frame: NSRect, region: Region) -> Bool {
            if case .topPanel(let revealed) = region {
                let height = revealed ? frame.height : min(8, frame.height)
                return NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height).contains(point)
            }
            guard case .sidebar(let position) = region else { return false }
            // Extend the tracked strip or panel toward the outside of the window.
            let corridor = NSRect(
                x: frame.minX - (position == .left ? 24 : 0), y: frame.minY - 8,
                width: frame.width + 24, height: frame.height + 16)
            return corridor.contains(point)
        }
        private func sample() {
            guard local != nil || global != nil, let window, !window.ignoresMouseEvents else { return }
            if case .sidebar = region, !window.isKeyWindow || !NSApp.isActive || window.attachedSheet != nil {
                report(false)
                return
            }
            sample(at: NSEvent.mouseLocation)
        }
        func sample(at point: NSPoint) {
            guard let window else { return }
            let frame = window.convertToScreen(convert(bounds, to: nil))
            report(Self.contains(point, frame: frame, region: region))
        }
        private func report(_ value: Bool) {
            guard inside != value else { return }
            inside = value
            changed?(value)
        }
        @objc private func keyWindowChanged() {
            if case .sidebar = region { refresh() }
        }
        func refresh() { DispatchQueue.main.async { [weak self] in self?.sample() } }
        func stop() {
            if let local { NSEvent.removeMonitor(local) }
            if let global { NSEvent.removeMonitor(global) }
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            local = nil; global = nil; inside = nil
        }
    }
}
