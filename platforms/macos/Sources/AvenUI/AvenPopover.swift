import AppKit
import Combine
import SwiftUI

extension View {
    func avenPopover<Panel: View>(
        isPresented: Binding<Bool>, edge: Edge = .bottom, hover: Bool = false, priority: Int = 0,
        presentationID: UUID? = nil,
        @ViewBuilder content: @escaping () -> Panel
    ) -> some View {
        modifier(
            AvenPopoverAnchor(
                isPresented: isPresented, edge: edge, hover: hover, priority: priority,
                presentationID: presentationID, panel: content))
    }

    func avenPopover<Item: Identifiable, Panel: View>(
        item: Binding<Item?>, edge: Edge = .bottom, @ViewBuilder content: @escaping (Item) -> Panel
    ) -> some View {
        avenPopover(
            isPresented: Binding(
                get: { item.wrappedValue != nil },
                set: { if !$0 { item.wrappedValue = nil } }), edge: edge
        ) {
            if let value = item.wrappedValue {
                content(value).id(value.id)
            }
        }
    }

    func avenPopoverHost(enabled: Bool = true, presentationChanged: @escaping (Bool) -> Void = { _ in }) -> some View {
        overlayPreferenceValue(AvenPopoverKey.self) { entries in
            GeometryReader { geometry in
                let frame = CGRect(origin: .zero, size: geometry.size)
                let candidate =
                    entries.last { $0.priority > 0 && frame.intersects(geometry[$0.anchor]) }
                    ?? entries.last { !$0.hover && frame.intersects(geometry[$0.anchor]) }
                    ?? entries.last { frame.intersects(geometry[$0.anchor]) }
                let entry = enabled ? candidate : nil
                AvenPopoverPresentation(item: entry, identity: \.id) { entry in
                    let limit = frame.insetBy(dx: AvenPopoverLayout.margin, dy: AvenPopoverLayout.margin).size
                    AvenPopoverLayout(anchor: geometry[entry.anchor], edge: entry.edge) {
                        AvenPopoverSurface { entry.content }
                            .environment(\.avenPopoverSizeLimit, limit)
                            .background(AvenPopoverRegion(consumeOutsideClick: !entry.hover, dismiss: entry.dismiss))
                            .accessibilityAddTraits(entry.hover ? [] : .isModal)
                            .focusSection()
                    }
                }
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .onChange(of: entry != nil, initial: true) { _, presented in presentationChanged(presented) }
            }
        }
        .transformPreference(AvenPopoverKey.self) { $0.removeAll() }
    }
}

private struct AvenPopoverSizeLimitKey: EnvironmentKey {
    static let defaultValue = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
}

extension EnvironmentValues {
    var avenPopoverSizeLimit: CGSize {
        get { self[AvenPopoverSizeLimitKey.self] }
        set { self[AvenPopoverSizeLimitKey.self] = newValue }
    }
}

private struct AvenPopoverEntry {
    let id: UUID
    let anchor: Anchor<CGRect>
    let edge: Edge
    let hover: Bool
    let priority: Int
    let content: AnyView
    let dismiss: () -> Void
}

private struct AvenPopoverKey: PreferenceKey {
    static let defaultValue: [AvenPopoverEntry] = []
    static func reduce(value: inout [AvenPopoverEntry], nextValue: () -> [AvenPopoverEntry]) {
        value.append(contentsOf: nextValue())
    }
}

/// Resolve anchors in the hosted list, then recreate them in the window
/// tree. Only the overlay observes changes, including live preview content.
@MainActor
final class AvenPopoverRelay: ObservableObject {
    fileprivate struct Item {
        let entry: AvenPopoverEntry
        let frame: CGRect
    }
    @Published fileprivate var items: [Item] = []

    private struct Sender: NSViewRepresentable {
        let relay: AvenPopoverRelay
        let items: [Item]

        func makeNSView(context: Context) -> NSView { NSView() }

        func updateNSView(_ view: NSView, context: Context) {
            DispatchQueue.main.async { [weak view, weak relay] in
                guard view?.window != nil, let relay, !items.isEmpty || !relay.items.isEmpty else { return }
                relay.items = items
            }
        }
    }

    func source<Content: View>(_ content: Content) -> some View {
        content.backgroundPreferenceValue(AvenPopoverKey.self) { entries in
            GeometryReader { geometry in
                Sender(relay: self, items: entries.map { Item(entry: $0, frame: geometry[$0.anchor]) })
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    struct Anchors: View {
        @ObservedObject var relay: AvenPopoverRelay

        var body: some View {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(relay.items, id: \.entry.id) { item in
                    Color.clear.frame(width: item.frame.width, height: item.frame.height)
                        .anchorPreference(key: AvenPopoverKey.self, value: .bounds) { anchor in
                            let entry = item.entry
                            return [
                                AvenPopoverEntry(
                                    id: entry.id, anchor: anchor, edge: entry.edge, hover: entry.hover,
                                    priority: entry.priority, content: entry.content, dismiss: entry.dismiss)
                            ]
                        }
                        .offset(x: item.frame.minX, y: item.frame.minY)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct AvenPopoverAnchor<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let edge: Edge
    let hover: Bool
    let priority: Int
    let presentationID: UUID?
    @ViewBuilder let panel: () -> Panel
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.transformAnchorPreference(key: AvenPopoverKey.self, value: .bounds) { entries, anchor in
            guard isPresented else { return }
            entries.append(
                AvenPopoverEntry(
                    id: presentationID ?? id, anchor: anchor, edge: edge, hover: hover, priority: priority,
                    content: AnyView(panel()), dismiss: { isPresented = false }))
        }
    }
}

struct AvenPopoverLayout: Layout {
    let anchor: CGRect
    let edge: Edge
    static let margin: CGFloat = 12
    static let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let panel = subviews.first else { return }
        let available = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        guard !available.isEmpty else { return }
        let fitted = panel.sizeThatFits(ProposedViewSize(available.size))
        let size = CGSize(width: min(fitted.width, available.width), height: min(fitted.height, available.height))
        let frame = Self.frame(
            size: size, anchor: anchor.offsetBy(dx: bounds.minX, dy: bounds.minY), edge: edge, in: available)
        panel.place(at: frame.origin, anchor: .topLeading, proposal: ProposedViewSize(frame.size))
    }

    static func frame(size: CGSize, anchor: CGRect, edge: Edge, in available: CGRect) -> CGRect {
        let left = anchor.minX - available.minX - gap
        let right = available.maxX - anchor.maxX - gap
        let above = anchor.minY - available.minY - gap
        let below = available.maxY - anchor.maxY - gap
        var x = anchor.midX - size.width / 2
        var y = anchor.midY - size.height / 2
        switch edge {
        case .trailing:
            x = right < size.width && left > right ? anchor.minX - gap - size.width : anchor.maxX + gap
        case .leading:
            x = left < size.width && right > left ? anchor.maxX + gap : anchor.minX - gap - size.width
        case .bottom:
            y = below < size.height && above > below ? anchor.minY - gap - size.height : anchor.maxY + gap
        case .top:
            y = above < size.height && below > above ? anchor.maxY + gap : anchor.minY - gap - size.height
        }
        return CGRect(
            x: max(available.minX, min(x, available.maxX - size.width)),
            y: max(available.minY, min(y, available.maxY - size.height)),
            width: size.width, height: size.height)
    }
}

struct AvenPopoverSurface<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        content()
            .background {
                SettingsBackdrop(themeColor: nil)
                Color.clear.contentShape(shape).onTapGesture {}.accessibilityHidden(true)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.32), radius: 20, y: 8)
            .contentShape(shape)
            .opacity(entered ? 1 : 0.4)
            .offset(y: entered || reduceMotion ? 0 : 5)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.16)) {
                    entered = true
                }
            }
    }
}

struct AvenPopoverPresentation<Item, ID: Hashable, Panel: View>: View {
    let item: Item?
    let identity: KeyPath<Item, ID>
    @ViewBuilder let panel: (Item) -> Panel

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let item {
                panel(item)
                    .id(item[keyPath: identity])
                    .transition(AvenPopoverDismissal())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.12), value: item?[keyPath: identity])
        .allowsHitTesting(item != nil)
        .accessibilityHidden(item == nil)
    }
}

private struct AvenPopoverClosingKey: EnvironmentKey {
    static let defaultValue = false
}

private struct AvenPopoverDismissal: Transition {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content, phase: TransitionPhase) -> some View {
        let closing = phase == .didDisappear
        content
            .opacity(closing ? 0 : 1)
            .offset(y: closing && !reduceMotion ? 5 : 0)
            .allowsHitTesting(!closing)
            .accessibilityHidden(closing)
            .environment(\.avenPopoverClosing, closing)
    }
}

private extension EnvironmentValues {
    var avenPopoverClosing: Bool {
        get { self[AvenPopoverClosingKey.self] }
        set { self[AvenPopoverClosingKey.self] = newValue }
    }
}

struct AvenPopoverRegion: NSViewRepresentable {
    var consumeOutsideClick = true
    let dismiss: () -> Void
    @Environment(\.avenPopoverClosing) private var closing

    func makeNSView(context: Context) -> RegionView { RegionView() }

    func updateNSView(_ view: RegionView, context: Context) {
        view.consumeOutsideClick = consumeOutsideClick
        view.dismiss = closing ? nil : dismiss
        view.register()
    }

    static func dismantleNSView(_ view: RegionView, coordinator: ()) { view.dismiss = nil }

    final class RegionView: NSView {
        var dismiss: (() -> Void)?
        var consumeOutsideClick = true
        private var windowActivity: AnyCancellable?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowActivity = window.map {
                NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: $0)
                    .sink { [weak self] _ in self?.dismiss?() }
            }
            register()
        }

        func register() {
            guard dismiss != nil else { return }
            (window as? AvenPopoverWindow)?.popoverRegion = self
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

class AvenPopoverWindow: NSWindow {
    weak var popoverRegion: AvenPopoverRegion.RegionView?
    private var dismissedButton: Int?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if dismissedButton == event.buttonNumber { dismissedButton = nil }
            if let region = popoverRegion, let dismiss = region.dismiss,
                !region.bounds.contains(region.convert(event.locationInWindow, from: nil))
            {
                dismiss()
                if region.consumeOutsideClick {
                    dismissedButton = event.buttonNumber
                    return
                }
            }
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if dismissedButton == event.buttonNumber { return }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if dismissedButton == event.buttonNumber {
                dismissedButton = nil
                return
            }
        case .keyDown where event.keyCode == 53 && (firstResponder as? NSTextView)?.hasMarkedText() != true:
            if let dismiss = popoverRegion?.dismiss { dismiss(); return }
        default: break
        }
        super.sendEvent(event)
    }
}
