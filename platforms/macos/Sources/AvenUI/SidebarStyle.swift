import AppKit
import AvenKit
import SwiftUI

private struct SidebarHoverEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var sidebarHoverEnabled: Bool {
        get { self[SidebarHoverEnabledKey.self] }
        set { self[SidebarHoverEnabledKey.self] = newValue }
    }
}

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

struct SidebarHover: ViewModifier {
    var radius: CGFloat = 8
    var trailingRadius: CGFloat?
    var pressed = false
    var hoverOpacity = 0.08
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.sidebarHoverEnabled) private var hoverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: radius,
            bottomTrailingRadius: trailingRadius ?? radius,
            topTrailingRadius: trailingRadius ?? radius, style: .circular)
    }
    func body(content: Content) -> some View {
        content.contentShape(shape)
            .background(
                .primary.opacity(enabled && hoverEnabled ? (pressed ? 0.14 : hovered ? hoverOpacity : 0) : 0), in: shape
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct AvenButtonStyle: ButtonStyle {
    enum Layout { case label, icon(CGFloat), row }
    var layout: Layout = .label
    var radius: CGFloat = 8
    var trailingRadius: CGFloat?
    var hoverOpacity = 0.08

    @ViewBuilder
    private func label(_ label: Configuration.Label) -> some View {
        switch layout {
        case .label: label.padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 28)
        case .icon(let size): label.frame(width: size, height: size)
        case .row: label
        }
    }
    func makeBody(configuration: Configuration) -> some View {
        label(configuration.label).modifier(
            SidebarHover(
                radius: radius, trailingRadius: trailingRadius, pressed: configuration.isPressed,
                hoverOpacity: hoverOpacity))
    }
}

struct WindowHoverRegion: NSViewRepresentable {
    static func sidebarDragFrame(in bounds: CGRect, position: SidebarPosition, width: CGFloat, revealed: Bool) -> CGRect
    {
        let span = min(bounds.width, revealed ? width : 24)
        return CGRect(
            x: position == .left ? bounds.minX : bounds.maxX - span,
            y: bounds.minY, width: span, height: bounds.height)
    }

    enum Region { case sidebar(SidebarPosition), topPanel(revealed: Bool) }
    let region: Region
    var holdUntilMovement = false
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> HoverView {
        let view = HoverView()
        if holdUntilMovement { view.returnPointer = NSEvent.mouseLocation }
        return view
    }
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
        var returnPointer: NSPoint?
        private lazy var sidebarTracking = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self,
            userInfo: nil)

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if case .sidebar = region, !trackingAreas.contains(sidebarTracking) { addTrackingArea(sidebarTracking) }
        }
        override func mouseEntered(with event: NSEvent) { sample(event) }
        override func mouseExited(with event: NSEvent) { sample(event) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window, !window.ignoresMouseEvents else { return }
            local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                self?.sample(event); return event
            }
            global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) {
                [weak self] event in
                self?.sample(event)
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
        private func sample(_ event: NSEvent? = nil) {
            guard local != nil || global != nil, let window, !window.ignoresMouseEvents else { return }
            if case .sidebar = region, !window.isKeyWindow || !NSApp.isActive || window.attachedSheet != nil {
                returnPointer = nil
                report(false)
                return
            }
            let point =
                event.flatMap { event in
                    event.window?.convertPoint(toScreen: event.locationInWindow)
                } ?? NSEvent.mouseLocation
            sample(at: point)
        }
        func sample(at point: NSPoint) {
            guard let window else { return }
            sample(at: point, frame: window.convertToScreen(convert(bounds, to: nil)))
        }
        func sample(at point: NSPoint, frame: NSRect) {
            // A two-finger return can leave the cursor over the wider drawer's
            // old bounds. Do not immediately hide the newly revealed sidebar.
            if point == returnPointer { report(true); return }
            returnPointer = nil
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
