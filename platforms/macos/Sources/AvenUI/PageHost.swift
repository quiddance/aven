import AppKit
import AvenBridge
import QuartzCore
import SwiftUI

enum BrowserShape {
    // Web content rounding is independent of the native window's outer shape.
    static let cornerRadius: CGFloat = 10
}

extension AVPage {
    var failureNotice: String? {
        // Chromium already presents navigation failures in its error page.
        guard let failure, !failure.hasPrefix("net::") else { return nil }
        return failure
    }
}

private struct PageOpacityKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var pageOpacity: CGFloat {
        get { self[PageOpacityKey.self] }
        set { self[PageOpacityKey.self] = newValue }
    }
}

struct PageHost: View {
    let page: AVPage?
    var retainedPages: [AVPage] = []
    var focused = true
    var contentVisible = true
    var acceptsInput = true
    var rounded = true
    @Environment(\.pageOpacity) private var opacity

    var body: some View {
        VStack(spacing: 0) {
            if contentVisible, let controller = page?.pdfController ?? nil {
                PDFToolbar(controller: controller)
                    .id(ObjectIdentifier(controller))
                    .opacity(opacity)
                    .allowsHitTesting(acceptsInput)
            }
            PageSurface(
                page: page, retainedPages: retainedPages, focused: focused,
                contentVisible: contentVisible, acceptsInput: acceptsInput, rounded: rounded)
        }
    }
}

private struct PageSurface: NSViewRepresentable {
    let page: AVPage?
    var retainedPages: [AVPage] = []
    var focused = true
    var contentVisible = true
    var acceptsInput = true
    var rounded = true
    @Environment(\.pageOpacity) private var opacity
    func makeNSView(context: Context) -> NSView {
        let host = PageContainer()
        host.acceptsInput = acceptsInput
        host.rounded = rounded
        host.wantsPageFocus = focused && contentVisible
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.setPage(page, retaining: retainedPages)
        host.revealContent(contentVisible)
        host.present(opacity, animated: false)
        DispatchQueue.main.async { [weak host] in
            host?.refreshGeometry()
            host?.focusPage()
        }
        return host
    }
    func updateNSView(_ view: NSView, context: Context) {
        guard let host = view as? PageContainer else { return }
        host.acceptsInput = acceptsInput
        host.rounded = rounded
        host.wantsPageFocus = focused && contentVisible
        host.setPage(page, retaining: retainedPages)
        host.present(opacity, animated: context.transaction.animation != nil)
        host.revealContent(contentVisible)
        host.needsLayout = true
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private final class PageContainer: NSView {
    var acceptsInput = true
    var rounded = true
    var wantsPageFocus = false
    private var presentedOpacity: CGFloat = 1
    private var page: AVPage?
    private var rendererSize: NSSize?
    override func hitTest(_ point: NSPoint) -> NSView? {
        acceptsInput ? super.hitTest(point) : nil
    }
    func setPage(_ value: AVPage?, retaining pages: [AVPage]) {
        // Transient previews and real split panes keep their ordinary single-page handoff.
        if pages.isEmpty, let value {
            guard page !== value else { return }
            page = value
            let native = value.nativeView
            let previous = subviews.filter { $0 !== native }
            native.removeFromSuperview()
            native.autoresizingMask = []
            if bounds.width >= 1, bounds.height >= 1, native.frame.size != bounds.size {
                native.setFrameSize(bounds.size)
            }
            addSubview(native)
            for view in previous { view.removeFromSuperview() }
            rendererSize = nil
            refreshGeometry()
            focusPage()
            return
        }
        // Keep warm surfaces in this window; never take an inactive view from another host.
        let retained = pages.map(\.nativeView).filter { $0.superview == nil || $0.superview === self }
        let native = value?.nativeView
        let wanted = Set((retained + [native].compactMap { $0 }).map(ObjectIdentifier.init))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for view in subviews where !wanted.contains(ObjectIdentifier(view)) { view.removeFromSuperview() }
            let changed = page !== value
            page = value
            if changed, let native, native.superview !== self {
                native.removeFromSuperview()
                native.autoresizingMask = []
                if bounds.width >= 1, bounds.height >= 1, native.frame.size != bounds.size {
                    native.setFrameSize(bounds.size)
                }
                addSubview(native)
            }
            for view in subviews where view !== native { view.isHidden = true }
            if changed {
                rendererSize = nil
                refreshGeometry()
                focusPage()
            }
        }
    }
    func focusPage() {
        guard wantsPageFocus, window != nil, page?.nativeView.superview === self else { return }
        page?.focus()
    }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        refreshGeometry()
    }
    override func setBoundsSize(_ size: NSSize) {
        super.setBoundsSize(size)
        refreshGeometry()
    }
    override func layout() {
        super.layout()
        refreshGeometry()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); rendererSize = nil; refreshGeometry() }
    func refreshGeometry() {
        if let native = page?.nativeView, native.superview === self {
            let size = bounds.size
            // A replacement host starts at zero; preserve the page's existing compositor surface until layout.
            guard size.width >= 1, size.height >= 1 else { updateRounding(); return }
            if native.frame.origin != bounds.origin { native.setFrameOrigin(bounds.origin) }
            if window == nil {
                if native.frame.size != size { native.setFrameSize(size) }
            } else if rendererSize != size || native.frame.size != size {
                rendererSize = size
                page?.resize(to: size)
            }
        }
        updateRounding()
    }
    func revealContent(_ visible: Bool) {
        guard let native = page?.nativeView, native.superview === self else { return }
        let alpha: CGFloat = visible ? 1 : 0
        guard native.alphaValue != alpha else { return }
        native.alphaValue = alpha
        if visible {
            rendererSize = nil
            focusPage()
        }
    }
    func present(_ opacity: CGFloat, animated: Bool) {
        updateRounding()
        guard opacity != presentedOpacity else { return }
        presentedOpacity = opacity
        let animate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.24 : 0
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            if animate { animator().alphaValue = opacity } else { alphaValue = opacity }
        }
    }
    private func updateRounding() {
        let radius = !rounded || window?.styleMask.contains(.fullScreen) == true ? 0 : BrowserShape.cornerRadius
        guard let layer, layer.cornerRadius != radius else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = radius
        CATransaction.commit()
    }
}
