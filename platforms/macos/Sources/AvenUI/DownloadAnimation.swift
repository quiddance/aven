import AppKit
import AvenKit
import QuartzCore
import SwiftUI

struct DownloadLandingPad: NSViewRepresentable {
    let flight: DownloadFlight?
    let reducedMotion: Bool
    let arrived: () -> Void

    func makeNSView(context: Context) -> DownloadLandingView { DownloadLandingView() }

    func updateNSView(_ view: DownloadLandingView, context: Context) {
        view.arrived = arrived
        view.motionAllowed = !reducedMotion
        guard let flight, !reducedMotion else {
            view.last = flight?.id
            view.cancel()
            return
        }
        guard view.last != flight.id else { return }
        view.last = flight.id
        DispatchQueue.main.async { [weak view] in
            guard let view, view.motionAllowed, view.last == flight.id else { return }
            view.fly(from: flight.origin)
        }
    }

    static func dismantleNSView(_ view: DownloadLandingView, coordinator: ()) { view.cancel() }
}

final class DownloadLandingView: NSView, CAAnimationDelegate {
    var last: UUID?
    var motionAllowed = true
    var arrived: () -> Void = {}
    private(set) var overlay: NSView?
    private var animationID: UUID?

    override var frame: NSRect {
        didSet { if frame != oldValue { cancel() } }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        if newOrigin != frame.origin { cancel() }
        super.setFrameOrigin(newOrigin)
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { cancel() }
        super.setFrameSize(newSize)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancel() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewWillStartLiveResize() {
        cancel()
        super.viewWillStartLiveResize()
    }

    func cancel() {
        animationID = nil
        overlay?.layer?.sublayers?.forEach { $0.removeAllAnimations() }
        overlay?.removeFromSuperview()
        overlay = nil
    }

    func fly(from screenPoint: NSPoint) {
        cancel()
        guard motionAllowed, let window, window.isVisible, !window.isMiniaturized,
            !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty, let content = window.contentView,
            let container = content.superview
        else { return }
        let start = content.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        guard start.x.isFinite, start.y.isFinite, content.bounds.contains(start) else {
            arrived()
            return
        }
        let overlay = DownloadLandingView(frame: content.convert(content.bounds, to: container))
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.setAccessibilityElement(false)
        // SwiftUI owns the hosting view's subviews; keep the flight beside it.
        container.addSubview(overlay, positioned: .above, relativeTo: content)
        self.overlay = overlay
        let origin = overlay.convert(start, from: content)
        let end = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: overlay)
        let path = CGMutablePath()
        path.move(to: origin)
        path.addQuadCurve(
            to: end,
            control: CGPoint(
                x: origin.x + (end.x - origin.x) * 0.3,
                y: min(overlay.bounds.maxY - 16, max(origin.y, end.y) + 100)))
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 26, height: 30)
        layer.position = end
        layer.opacity = 0
        layer.contents = AvenIcon.image("doc.fill", size: 30, color: .white)
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 4
        layer.contentsGravity = .resizeAspect
        overlay.layer?.addSublayer(layer)
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [1, 0.9, 0.3]
        scale.keyTimes = [0, 0.7, 1]
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0]
        opacity.keyTimes = [0, 0.12, 0.82, 1]
        let group = CAAnimationGroup()
        group.animations = [move, scale, opacity]
        group.duration = 0.52
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.1, 0.32, 1)
        let id = UUID()
        animationID = id
        group.delegate = self
        group.setValue(id.uuidString, forKey: "AvenFlightID")
        layer.add(group, forKey: "AvenDownloadFlight")
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        guard let value = anim.value(forKey: "AvenFlightID") as? String,
            animationID?.uuidString == value
        else { return }
        animationID = nil
        overlay?.removeFromSuperview()
        overlay = nil
        guard flag, motionAllowed, let window, window.isVisible,
            !window.isMiniaturized, !isHiddenOrHasHiddenAncestor
        else { return }
        arrived()
    }
}
