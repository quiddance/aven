import AppKit
import AvenBridge
import QuartzCore
import SwiftUI

enum BrowserShape {
    // Web content rounding is independent of the native window's outer shape.
    static let cornerRadius: CGFloat = 10
}

private struct PageOpacityKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var pageOpacity: CGFloat {
        get { self[PageOpacityKey.self] }
        set { self[PageOpacityKey.self] = newValue }
    }
}

struct PageHost: NSViewRepresentable {
    let page: AVPage
    var focused = true
    var contentVisible = true
    var acceptsInput = true
    @Environment(\.pageOpacity) private var opacity
    func makeNSView(context: Context) -> NSView {
        let host = PageContainer()
        host.acceptsInput = acceptsInput
        host.wantsPageFocus = focused && contentVisible
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.setPage(page)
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
        host.wantsPageFocus = focused && contentVisible
        host.setPage(page)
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
    var wantsPageFocus = false
    private var presentedOpacity: CGFloat = 1
    private var page: AVPage?
    private var rendererSize: NSSize?
    override func hitTest(_ point: NSPoint) -> NSView? {
        acceptsInput ? super.hitTest(point) : nil
    }
    func setPage(_ value: AVPage) {
        guard page !== value else { return }
        subviews.first?.removeFromSuperview()
        page = value
        rendererSize = nil
        let native = value.nativeView
        native.removeFromSuperview()
        native.autoresizingMask = []
        addSubview(native)
        refreshGeometry()
    }
    func focusPage() {
        guard wantsPageFocus, window != nil, subviews.first?.superview === self else { return }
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
        if let native = subviews.first, native.superview === self {
            if native.frame.origin != bounds.origin { native.setFrameOrigin(bounds.origin) }
            let size = bounds.size
            if window == nil || size.width < 1 || size.height < 1 {
                if native.frame.size != size { native.setFrameSize(size) }
            } else if rendererSize != size || native.frame.size != size {
                rendererSize = size
                page?.resize(to: size)
            }
        }
        updateRounding()
    }
    func revealContent(_ visible: Bool) {
        guard let native = subviews.first, native.superview === self else { return }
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
        let radius = window?.styleMask.contains(.fullScreen) == true ? 0 : BrowserShape.cornerRadius
        guard let layer, layer.cornerRadius != radius else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = radius
        CATransaction.commit()
    }
}
