import AppKit
import ObjectiveC.runtime
import SwiftUI

@MainActor
final class WindowControlsCoordinator {
    private let buttons: [(button: NSButton, parent: NSView?, frame: NSRect)]
    private weak var host: WindowControlsView?

    init(window: NSWindow) {
        buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap {
            guard let button = window.standardWindowButton($0) else { return nil }
            if button.superview != nil,
                let standalone = NSWindow.standardWindowButton($0, for: window.styleMask)
            {
                // AppKit continues positioning its title-bar buttons after reparenting.
                button.isHidden = true
                standalone.target = button.target
                standalone.action = button.action
                WindowControlsView.enableNativeRollover(for: standalone)
                return (standalone, nil, standalone.frame)
            }
            return (button, button.superview, button.frame)
        }
        buttons.forEach { $0.button.isHidden = true }
    }

    func install(in view: WindowControlsView) {
        host = view
        update()
    }

    func remove(from view: WindowControlsView) {
        view.setHovered(false)
        for entry in buttons where entry.button.superview === view {
            if let parent = entry.parent {
                parent.addSubview(entry.button)
            } else {
                entry.button.removeFromSuperview()
            }
            entry.button.frame = entry.frame
            entry.button.isHidden = true
        }
        if host === view { host = nil }
    }

    func update() {
        for (index, entry) in buttons.enumerated() {
            guard let host, host.window != nil else {
                if !entry.button.isHidden { entry.button.isHidden = true }
                continue
            }
            if entry.button.superview !== host { host.addSubview(entry.button) }
            if entry.button.isHidden { entry.button.isHidden = false }
            let origin = NSPoint(
                x: 12 + CGFloat(index) * 23 - entry.button.frame.width / 2,
                y: (host.bounds.height - entry.button.frame.height) / 2)
            if entry.button.frame.origin != origin { entry.button.setFrameOrigin(origin) }
        }
        if host?.window?.isKeyWindow == false { host?.setHovered(false) }
    }
}

final class WindowControlsView: NSView {
    private weak var controls: WindowControlsCoordinator?
    private var hoverArea: NSTrackingArea?
    private var hovered = false

    // shortcut: standalone controls need the AppKit cell's rollover state until it has a public setter.
    static func enableNativeRollover(for button: NSButton) {
        let selector = NSSelectorFromString("_bezelInteractionState")
        guard let cell = button.cell, let base = object_getClass(cell),
            let method = class_getInstanceMethod(base, selector), let encoding = method_getTypeEncoding(method),
            String(cString: encoding) == "q16@0:8"
        else { return }
        let name = "AvenRollover_" + NSStringFromClass(base)
        if let subclass = NSClassFromString(name) {
            object_setClass(cell, subclass)
            return
        }
        guard let subclass = objc_allocateClassPair(base, name, 0) else { return }
        let original = unsafeBitCast(
            method_getImplementation(method), to: (@convention(c) (NSCell, Selector) -> Int).self)
        let rollover: @convention(block) (NSCell) -> Int = { cell in
            let state = original(cell, selector)
            return MainActor.assumeIsolated {
                if state == 0, (cell.controlView?.superview as? WindowControlsView)?.hovered == true {
                    return 4
                }
                return state
            }
        }
        let implementation = imp_implementationWithBlock(rollover)
        guard class_addMethod(subclass, selector, implementation, encoding) else {
            imp_removeBlock(implementation)
            objc_disposeClassPair(subclass)
            return
        }
        objc_registerClassPair(subclass)
        object_setClass(cell, subclass)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        hovered = value
        for case let button as NSButton in subviews {
            if let cell = button.cell { button.updateCell(cell) }
        }
    }

    func attach() {
        guard
            let ownerControls = (window?.windowController as? AvenWindowController)?.windowControls
                ?? (window?.windowController as? GlanceWindowController)?.windowControls
        else { return }
        controls = ownerControls
        ownerControls.install(in: self)
    }

    func detach() { controls?.remove(from: self); controls = nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
    override func layout() { super.layout(); controls?.update() }
}

struct WindowControls: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowControlsView { WindowControlsView() }
    func updateNSView(_ view: WindowControlsView, context: Context) { view.attach() }
    static func dismantleNSView(_ view: WindowControlsView, coordinator: ()) { view.detach() }
}
