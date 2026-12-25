import AppKit
import AvenBridge
import SwiftUI

enum QuickViewPhase { case origin, presented, maximized }

struct QuickViewPresentedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct QuickViewLayout {
    static let animation = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
    static let originScale: CGFloat = 0.08
    static let sourceScale: CGFloat = 0.96
    static let sourceOpacity: CGFloat = 0.6
    let area: CGSize
    var preview: CGSize { CGSize(width: area.width * 0.75, height: area.height * 0.95) }
    var identityHeight: CGFloat { min(24, area.height - preview.height) }
    var center: CGPoint { CGPoint(x: area.width / 2, y: area.height / 2) }
    func origin(_ point: CGPoint?) -> CGPoint {
        guard let point else { return center }
        return CGPoint(x: min(max(0, point.x), area.width), y: min(max(0, point.y), area.height))
    }
}

struct QuickViewHost<Content: View>: View {
    @ObservedObject var coordinator: GlanceCoordinator
    var sourceID: UUID? = nil
    var covered = false
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { geometry in
            let session = coordinator.quickView(for: sourceID)
            let presented = !covered && session?.phase == .presented
            ZStack(alignment: .topLeading) {
                content.frame(width: geometry.size.width, height: geometry.size.height)
                    .modifier(QuickViewSource(presented: presented))
                    .allowsHitTesting(session == nil).accessibilityHidden(session != nil)
                if let session {
                    // Retain the renderer so revealing it does not enqueue a fresh focus request.
                    WebQuickView(session: session, coordinator: coordinator, covered: covered)
                        .id(session.id)
                        .opacity(covered ? 0 : 1)
                        .allowsHitTesting(!covered)
                        .accessibilityHidden(covered)
                }
            }
        }
    }
}

struct QuickViewSource: ViewModifier {
    let presented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageOpacity) private var sourceOpacity

    func body(content: Content) -> some View {
        content
            .scaleEffect(presented && !reduceMotion ? QuickViewLayout.sourceScale : 1)
            .environment(\.pageOpacity, presented ? QuickViewLayout.sourceOpacity : sourceOpacity)
    }
}

/// One modal for links, downloads, media and clipboard items. The owner supplies its
/// identity, native content and only the actions that apply to that content.
struct QuickViewPresentation<Identity: View, Content: View, Actions: View>: View {
    let phase: QuickViewPhase
    let screenPoint: NSPoint?
    let interactive: Bool
    let closeHint: String
    var closeHighlighted = false
    var focusClose = false
    let begin: () -> Void
    let close: () -> Void
    @ViewBuilder var identity: Identity
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var closeFocused: Bool
    @State private var origin: CGPoint?
    @State private var started = false

    var body: some View {
        GeometryReader { geometry in
            let layout = QuickViewLayout(area: geometry.size)
            let maximized = phase == .maximized
            let collapsed = phase == .origin
            let size = maximized ? geometry.size : layout.preview
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
                VStack(spacing: 0) {
                    if !maximized {
                        identity
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: layout.identityHeight)
                            .background {
                                Color(nsColor: .windowBackgroundColor)
                                    .clipShape(
                                        .rect(
                                            topLeadingRadius: BrowserShape.cornerRadius,
                                            topTrailingRadius: BrowserShape.cornerRadius))
                            }
                    }
                    content.frame(width: size.width, height: size.height)
                        .overlay(alignment: .topTrailing) {
                            controls.offset(x: 44).opacity(phase == .presented ? 1 : 0)
                                .allowsHitTesting(phase == .presented)
                        }
                }
                .frame(width: size.width)
                .scaleEffect(collapsed && !reduceMotion ? QuickViewLayout.originScale : 1)
                .background {
                    Color(nsColor: .textBackgroundColor)
                        .clipShape(.rect(cornerRadius: BrowserShape.cornerRadius))
                        .opacity(collapsed ? 0 : 1)
                }
                .environment(\.pageOpacity, collapsed ? 0 : 1)
                .position(collapsed && !reduceMotion ? layout.origin(origin) : layout.center)
                .allowsHitTesting(interactive && !collapsed)
                .accessibilityHidden(!interactive || collapsed)
            }
            .background(
                QuickViewOrigin(screenPoint: screenPoint) { point in
                    if origin != point { origin = point }
                    if screenPoint == nil || point != nil { start() }
                }
            )
            .onAppear { if screenPoint == nil || reduceMotion { start() } }
            .onChange(of: interactive, initial: true) {
                if focusClose && interactive { closeFocused = true }
            }
        }
        .preference(key: QuickViewPresentedKey.self, value: phase == .presented)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick View")
    }

    private func start() {
        guard !started else { return }
        started = true
        DispatchQueue.main.async { begin() }
    }

    private var controls: some View {
        VStack(spacing: 4) {
            Button(action: close) {
                Image(avenSymbol: "xmark").frame(width: 28, height: 28)
                    .background(
                        .tint.opacity(closeHighlighted ? 0.35 : 0), in: RoundedRectangle(cornerRadius: 6))
            }
            .focused($closeFocused)
            .help(closeHint)
            .accessibilityLabel("Close Quick View")
            .accessibilityValue(closeHighlighted ? closeHint : "")
            actions
        }
        .font(.system(size: 12, weight: .semibold)).buttonStyle(AvenButtonStyle(layout: .icon(28)))
        .padding(4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct WebQuickView: View {
    @ObservedObject var session: GlanceSession
    @ObservedObject var coordinator: GlanceCoordinator
    let covered: Bool
    @State private var address = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        QuickViewPresentation(
            phase: session.phase, screenPoint: session.openingScreenPoint,
            interactive: !session.closing && session.contentRevealed,
            closeHint: closeHint, closeHighlighted: session.closeHighlighted,
            begin: beginPresentation, close: { coordinator.close(session.id) }
        ) {
            if let page = session.page { siteIdentity(page) }
        } content: {
            pageContents
        } actions: {
            if coordinator.canMaximize(session) {
                Button {
                    coordinator.maximize(session)
                } label: {
                    Image(avenSymbol: "arrow.up.left.and.arrow.down.right").frame(width: 28, height: 28)
                }
                .help("Maximize into a New Tab").accessibilityLabel("Maximize Quick View")
            }
            if coordinator.canOpenInSplit(session) {
                Button {
                    coordinator.openInSplit(session)
                } label: {
                    Image(avenSymbol: "rectangle.split.2x1").frame(width: 28, height: 28)
                }
                .help("Open in Split").accessibilityLabel("Open in Split")
            }
        }
        .onChange(of: session.addressFocusRequest) {
            address = session.record.url.absoluteString; session.editingAddress = true
            DispatchQueue.main.async { addressFocused = true }
        }
        .onChange(of: addressFocused) { if !addressFocused { session.editingAddress = false } }
    }

    private func beginPresentation() {
        guard !session.closing else { return }
        coordinator.animate(session, to: .presented) {
            guard !session.closing, session.phase == .presented else { return }
            session.contentRevealed = true
        }
    }

    private func siteIdentity(_ page: AVPage) -> some View {
        let url = page.committedURL
        let host = url?.host(percentEncoded: true)
        let identity =
            host.map { host in url?.port.map { "\(host):\($0)" } ?? host }
            ?? (url?.isFileURL == true ? "Local file" : "Quick View")
        let current = url == page.url
        let secure = current && page.connectionSecurity == .secure && url?.scheme == "https"
        let insecure = current && page.connectionSecurity.isInsecure(for: url)
        return HStack(spacing: 6) {
            if secure || insecure {
                Image(avenSymbol: secure ? "lock.fill" : "exclamationmark.shield")
                    .accessibilityLabel(secure ? "Secure connection" : "Connection not secure")
            }
            Text(verbatim: identity).lineLimit(1).truncationMode(.middle)
            if !current { ProgressView().controlSize(.mini).accessibilityLabel("Navigating") }
        }
        .foregroundStyle(insecure ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        .help(identity)
        .accessibilityElement(children: .combine)
    }

    private var pageContents: some View {
        ZStack(alignment: .top) {
            if let page = session.page {
                PageHost(
                    page: page, focused: !covered && !session.editingAddress && session.contentRevealed,
                    contentVisible: session.contentRevealed, acceptsInput: !covered
                ).id(session.id)
                if let failure = page.failureNotice { Text(failure).padding(14).background(.regularMaterial) }
            } else if let error = session.error {
                Color(nsColor: .textBackgroundColor).clipShape(
                    RoundedRectangle(cornerRadius: BrowserShape.cornerRadius))
                AvenUnavailableView(
                    "Couldn’t open Quick View", avenSymbol: "exclamationmark.triangle", description: Text(error))
            } else {
                Color(nsColor: .textBackgroundColor).clipShape(
                    RoundedRectangle(cornerRadius: BrowserShape.cornerRadius))
            }
            if let request = session.page?.permissionRequest, session.contentRevealed && !session.closing {
                PermissionSiteButton(request: request)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if session.editingAddress {
                TextField("Search or Enter URL…", text: $address).textFieldStyle(.plain).focused($addressFocused)
                    .accessibilityLabel("Quick View address")
                    .onSubmit {
                        coordinator.navigate(address, session: session); session.editingAddress = false;
                        session.page?.focus()
                    }
                    .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(12)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !session.closing, !session.editingAddress {
                PageStatusControls(
                    loading: session.page?.failure == nil && session.error == nil && (session.page?.loading ?? true),
                    progress: session.page?.loadingProgress ?? 0
                ) {
                    if coordinator.store.spaceVPN.available {
                        VPNButton(
                            store: coordinator.store, vpn: coordinator.store.spaceVPN, spaceID: session.networkSpaceID)
                    }
                }.padding(.top, session.page?.permissionRequest == nil ? 0 : 36)
            }
        }
        .alert(
            "Quick View",
            isPresented: Binding(
                get: { session.error != nil && session.page != nil }, set: { if !$0 { session.error = nil } })
        ) {
            Button("OK") { session.error = nil }
        } message: {
            Text(session.error ?? "")
        }
    }
    private var closeHint: String {
        if session.closeHighlighted, coordinator.store.shortcuts(for: .dismissFeature).contains(.escape) {
            return "Press Escape again to close Quick View"
        }
        return coordinator.store.shortcutHelp("Close Quick View", .dismissFeature)
    }
}

struct QuickViewOrigin: NSViewRepresentable {
    let screenPoint: NSPoint?
    let changed: (CGPoint?) -> Void
    func makeNSView(context: Context) -> OriginView { OriginView() }
    func updateNSView(_ view: OriginView, context: Context) { view.point = screenPoint; view.changed = changed; view.needsLayout = true }
    final class OriginView: NSView {
        var point: NSPoint?
        var changed: ((CGPoint?) -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsLayout = true }
        override func layout() {
            super.layout()
            let local = point.flatMap { point in window.map { convert($0.convertPoint(fromScreen: point), from: nil) } }
            let changed = changed
            DispatchQueue.main.async { changed?(local) }
        }
    }
}
