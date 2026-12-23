import AppKit
import AvenKit
import SwiftUI

/// Capture only after a single ordinary pane is mounted. A mouse-down can
/// cancel an interactive swipe before its two panes leave the view tree.
struct SpacePaneMarker: NSViewRepresentable {
    let id: UUID
    let single: Bool

    final class Marker: NSView {
        var singleID: UUID?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.singleID = single ? id : nil }
}

/// Only the moving list has a separate hosting root. AppKit preserves the
/// window's global coordinates. SwiftUI preferences need explicit forwarding.
struct SpacePaneHost<Content: View>: View {
    let session: SidebarSwipeSession
    @ObservedObject var store: AvenStore
    let positions: SidebarScrollPositions
    let appearance: ColorScheme
    @State private var popovers = AvenPopoverRelay()
    let content: Content
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var quickView = false
    @State private var privateSpace: UUID?

    var body: some View {
        SpacePaneBridge(
            session: session, store: store, positions: positions, appearance: appearance,
            enabled: dropEnabled && !reduceMotion,
            selection: store.workspace.selectedSpaceID,
            content: popovers.source(content)
                .onPreferenceChange(QuickViewPresentedKey.self) { [binding = $quickView] in binding.wrappedValue = $0 }
                .onPreferenceChange(PrivateSpacePresentationKey.self) { [binding = $privateSpace] in
                    binding.wrappedValue = $0
                }
        )
        .overlay { AvenPopoverRelay.Anchors(relay: popovers) }
        .preference(key: QuickViewPresentedKey.self, value: quickView)
        .preference(key: PrivateSpacePresentationKey.self, value: privateSpace)
    }
}

private struct SpacePaneBridge<Content: View>: NSViewRepresentable {
    let session: SidebarSwipeSession
    let store: AvenStore
    let positions: SidebarScrollPositions
    let appearance: ColorScheme
    let enabled: Bool
    let selection: UUID
    let content: Content

    func makeNSView(context: Context) -> SpacePaneSurface {
        let view = SpacePaneSurface()
        view.positions = positions
        view.session = session
        session.paneSurface?.finish()
        session.paneSurface = view
        return view
    }

    func updateNSView(_ view: SpacePaneSurface, context: Context) {
        let values = context.environment
        let pane =
            content
            .environment(\.colorScheme, values.colorScheme)
            .environment(\.sidebarControlsVisible, values.sidebarControlsVisible)
            .environment(\.quickViewCoordinator, values.quickViewCoordinator)
            .environment(\.sidebarDropEnabled, values.sidebarDropEnabled)
            .environment(\.isEnabled, values.isEnabled)
        view.update(AnyView(pane), store: store, appearance: appearance, enabled: enabled, selection: selection)
    }

    static func dismantleNSView(_ view: SpacePaneSurface, coordinator: ()) {
        view.finish()
    }
}

/// Only cache owners subscribe. No timer or workspace update while idle.
@MainActor
final class ImageCachePressure {
    private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    init(trim: @escaping @MainActor () -> Void) {
        source.setEventHandler { MainActor.assumeIsolated { trim() } }
        source.resume()
    }
}

/// The window keeps only the most recently displayed ordinary panes. No
/// live views, page content, disk cache or second store subscription.
@MainActor
final class SpacePaneCache {
    private struct Picture {
        let space: AvenSpace
        let size: CGSize
        let scale: CGFloat
        // The list only scrolls vertically. AppKit can leave a fractional
        // horizontal clip origin when a row mounts during the edge reveal.
        let scrollY: CGFloat
        let image: CGImage
        var cost: Int { image.bytesPerRow * image.height }
    }
    private var pressure: ImageCachePressure?
    private var pictures: [Picture] = []

    init() {
        pressure = ImageCachePressure { [weak self] in self?.trim() }
    }

    func trim() {
        if pictures.count > 1 { pictures.removeSubrange(1...) }
    }

    private var appearance: ColorScheme?

    func updateAppearance(_ scheme: ColorScheme) {
        guard scheme != appearance else { return }
        appearance = scheme
        pictures.removeAll()
    }

    func image(for space: AvenSpace, size: CGSize, scale: CGFloat, scroll: CGPoint) -> CGImage? {
        guard space.protection == nil else { return nil }
        return pictures.first {
            $0.size == size && $0.scale == scale && scroll.y == $0.scrollY && $0.space == space
        }?.image
    }

    func remember(_ image: CGImage, for space: AvenSpace, size: CGSize, scale: CGFloat, scroll: CGPoint) {
        guard space.protection == nil else { return }
        pictures.removeAll { $0.space.id == space.id }
        pictures.insert(Picture(space: space, size: size, scale: scale, scrollY: scroll.y, image: image), at: 0)
        while pictures.count > 4 || pictures.reduce(0, { $0 + $1.cost }) > 24 * 1024 * 1024 {
            pictures.removeLast()
        }
    }

    func prune(_ spaces: [AvenSpace]) {
        pictures.removeAll { picture in
            !spaces.contains { $0.id == picture.space.id && $0 == picture.space }
        }
    }
}

private struct SpacePaneContent: View {
    let content: AnyView
    var preparing: UUID?

    var body: some View {
        content.environment(\.preparingSpace, preparing)
    }
}

@MainActor
final class SpacePaneSurface: NSView {
    weak var positions: SidebarScrollPositions?
    weak var session: SidebarSwipeSession?
    private let live = NSHostingView(rootView: SpacePaneContent(content: AnyView(EmptyView())))
    private let outgoing = CALayer()
    private let incoming = CALayer()
    private var current: UUID?
    private var ambientScheme: ColorScheme?
    private var canSlide = false
    private var token: UUID?
    private var route: (from: UUID, to: UUID)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        live.sizingOptions = []
        live.wantsLayer = true
        addSubview(live)
        for surface in [outgoing, incoming] {
            surface.zPosition = 1
            layer?.addSublayer(surface)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if live.frame != bounds {
            finish()
            live.frame = bounds
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow != window { finish() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        finish()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        token == nil ? super.hitTest(point) : nil
    }

    func update(_ content: AnyView, store: AvenStore, appearance: ColorScheme, enabled: Bool, selection: UUID) {
        let workspace = store.workspace
        if self.ambientScheme != appearance {
            finish()
            self.ambientScheme = appearance
            session?.paneCache.updateAppearance(appearance)
        }
        current = selection
        self.canSlide = enabled && store.librarySection == nil && !store.isPrivate
        if let route,
            !canSlide || route.to != current
                || !workspace.spaces.contains(where: { $0.id == route.from && $0.protection == nil })
                || !workspace.spaces.contains(where: { $0.id == route.to && $0.protection == nil })
        {
            finish()
        }
        live.rootView = SpacePaneContent(content: content)
    }

    private func scrollOrigin(in view: NSView) -> CGPoint? {
        if let scroll = view as? NSScrollView { return scroll.contentView.bounds.origin }
        for child in view.subviews {
            if let point = scrollOrigin(in: child) { return point }
        }
        return nil
    }

    private func markers(in view: NSView) -> [SpacePaneMarker.Marker] {
        if let marker = view as? SpacePaneMarker.Marker { return [marker] }
        return view.subviews.flatMap { markers(in: $0) }
    }

    private func capture() -> CGImage? {
        guard let bitmap = live.bitmapImageRepForCachingDisplay(in: live.bounds) else { return nil }
        live.cacheDisplay(in: live.bounds, to: bitmap)
        return bitmap.cgImage
    }

    func start(_ plan: SidebarSpaceSlide) -> Bool {
        guard canSlide, current == plan.outgoing.id, plan.outgoing.protection == nil, plan.incoming.protection == nil,
            let window, !(window.firstResponder is NSTextView), !bounds.isEmpty, live.frame == bounds,
            let cache = session?.paneCache, markers(in: live).map(\.singleID) == [plan.outgoing.id]
        else { return false }
        let size = bounds.size
        let scale = window.backingScaleFactor
        let scroll = scrollOrigin(in: live) ?? .zero
        guard let image = cache.image(for: plan.outgoing, size: size, scale: scale, scroll: scroll) ?? capture()
        else { return false }
        let restored = CGPoint(x: 0, y: positions?[plan.incoming.id] ?? 0)
        let target = cache.image(for: plan.incoming, size: size, scale: scale, scroll: restored)
        cache.remember(image, for: plan.outgoing, size: size, scale: scale, scroll: scroll)
        route = (plan.outgoing.id, plan.incoming.id)
        token = plan.id
        let distance = plan.incomingOffset(width: bounds.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoing.frame = bounds
        outgoing.contents = image
        if let target {
            live.alphaValue = 0
            incoming.frame = bounds
            incoming.contents = target
            animate(distance: distance, target: incoming)
        } else {
            // Lay out only the incoming list before publishing selection to
            // the window. Start both layers on the same clock even on a miss.
            live.rootView.preparing = plan.incoming.id
            live.layoutSubtreeIfNeeded()
            guard token == plan.id, markers(in: live).map(\.singleID) == [plan.incoming.id] else {
                finish()
                CATransaction.commit()
                return false
            }
            animate(distance: distance, target: live.layer)
        }
        CATransaction.commit()
        // Submit motion before the store publishes selection to the window.
        CATransaction.flush()
        return true
    }

    private func animate(distance: CGFloat, target: CALayer?) {
        guard let token, let target else { finish(); return }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        let rate = Float(max(1, window?.screen?.maximumFramesPerSecond ?? 60))
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
        animation.duration = 0.24
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, self.token == token else { return }
                self.finish()
            }
        }
        outgoing.setAffineTransform(CGAffineTransform(translationX: -distance, y: 0))
        animation.fromValue = 0
        animation.toValue = -distance
        outgoing.add(animation, forKey: "spaceSlide")
        animation.fromValue = distance
        animation.toValue = 0
        target.add(animation, forKey: "spaceSlide")
        CATransaction.commit()
    }

    func finish() {
        guard token != nil else { return }
        token = nil
        route = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for surface in [outgoing, incoming] {
            surface.removeAnimation(forKey: "spaceSlide")
            surface.contents = nil
            surface.setAffineTransform(.identity)
        }
        if live.rootView.preparing != nil { live.rootView.preparing = nil }
        live.layer?.removeAnimation(forKey: "spaceSlide")
        live.alphaValue = 1
        CATransaction.commit()
        session?.didFinish(self)
    }

}
