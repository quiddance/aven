import AppKit
import AvenKit
import SwiftUI

/// The preview never hosts the renderer: its live page stays with the source until a drop commits.
@MainActor
final class TabWindowDrag {
    private weak var controller: AvenWindowController?
    private weak var drag: TabDragSession?
    private weak var target: AvenWindowController?
    private var panel: NSPanel?
    private var image: NSImage?
    private var tabID: UUID?
    private var before: UUID?
    private var screenPoint = CGPoint.zero
    var previewWindow: NSWindow? { panel }

    init(controller: AvenWindowController, drag: TabDragSession) {
        self.controller = controller
        self.drag = drag
    }

    static func localPoint(_ screen: CGPoint, in window: NSWindow) -> CGPoint {
        guard let root = window.contentView else { return .zero }
        let point = root.convert(window.convertPoint(fromScreen: screen), from: nil)
        return CGPoint(x: point.x, y: root.isFlipped ? point.y : root.bounds.height - point.y)
    }

    static func screenPoint(_ local: CGPoint, in window: NSWindow) -> CGPoint {
        guard let root = window.contentView else { return .zero }
        let point = CGPoint(x: local.x, y: root.isFlipped ? local.y : root.bounds.height - local.y)
        return window.convertPoint(toScreen: root.convert(point, to: nil))
    }

    func update(_ id: UUID, at local: CGPoint) {
        guard let controller, let window = controller.window, let drag,
            drag.tabIDs.count == 1, let tab = controller.store.tab(id), !tab.pinned,
            tab.liveItem == nil, !controller.store.isPrivate
        else { cancel(); return }
        screenPoint = Self.screenPoint(local, in: window)
        let outside = !window.frame.contains(screenPoint)
        if drag.outsideWindow != outside { drag.outsideWindow = outside }
        guard outside else { hide(); return }
        if tabID != id {
            tabID = id
            if let page = controller.store.pages[id] {
                let url = page.url
                page.captureScreenshot(in: CGRect(x: 0, y: 0, width: 1, height: 1)) { [weak self, weak page] image in
                    MainActor.assumeIsolated {
                        guard let self, self.tabID == id, self.controller?.store.tab(id) != nil,
                            self.controller?.store.pages[id] === page, page?.url == url
                        else { return }
                        self.image = image
                        if let tab = self.controller?.store.tab(id) { self.renderContent(tab) }
                    }
                }
            }
        }
        let hovered =
            NSApp.orderedWindows.first {
                $0 !== window && $0.isVisible && !$0.isMiniaturized && $0.frame.contains(screenPoint)
                    && $0.windowController is AvenWindowController
            }?.windowController as? AvenWindowController
        if target !== hovered {
            if let target { _ = target.tabDrag.incomingTab(id, at: nil) }
            target = hovered
        }
        before = nil
        if let target, let destination = target.window,
            controller.store.canMoveTabToWindow(id, to: target.store), target.acceptsTabWindowDrop
        {
            before = target.tabDrag.incomingTab(id, at: Self.localPoint(screenPoint, in: destination))
        } else if let target {
            _ = target.tabDrag.incomingTab(id, at: nil)
        }
        render()
    }

    private func render() {
        guard let controller, let id = tabID, let tab = controller.store.tab(id), drag?.outsideWindow == true else {
            return
        }
        let frame = CGRect(x: screenPoint.x - 160, y: screenPoint.y - 204, width: 320, height: 224)
        if panel == nil {
            let preview = NSPanel(
                contentRect: CGRect(x: frame.minX, y: frame.maxY - 37, width: 260, height: 37),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            preview.isReleasedWhenClosed = false
            preview.backgroundColor = .clear
            preview.isOpaque = false
            preview.hasShadow = true
            preview.ignoresMouseEvents = true
            preview.hidesOnDeactivate = true
            preview.level = .floating
            preview.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = preview
            renderContent(tab)
            preview.orderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
                preview.animator().setFrame(frame, display: true)
            }
        } else {
            panel?.setFrameOrigin(frame.origin)
        }
    }

    private func renderContent(_ tab: AvenTab) {
        let content = DetachedTabPreview(title: tab.displayTitle, image: image)
        if let host = panel?.contentView as? NSHostingView<DetachedTabPreview> {
            host.rootView = content
        } else {
            panel?.contentView = NSHostingView(rootView: content)
        }
    }

    func drop() -> (() -> Void)? {
        guard drag?.outsideWindow == true else { return nil }
        guard let controller, let id = tabID, controller.store.tab(id) != nil else { return {} }
        let point = screenPoint, before = before
        if let target {
            guard target.acceptsTabWindowDrop,
                controller.store.canMoveTabToWindow(id, to: target.store)
            else { return {} }
            return { [weak controller, weak target] in
                guard let controller, let target,
                    controller.store.moveTabToWindow(id, to: target.store, before: before)
                else { return }
                target.window?.makeKeyAndOrderFront(nil)
            }
        }
        return { [weak controller] in
            guard let controller else { return }
            controller.detachTab(id, from: controller.store, at: point)
        }
    }

    private func hide() {
        if let target, let id = tabID { _ = target.tabDrag.incomingTab(id, at: nil) }
        target = nil
        before = nil
        panel?.close()
        panel = nil
    }

    func cancel() {
        hide()
        tabID = nil
        image = nil
    }
}

struct DetachedTabPreview: View {
    let title: String
    let image: NSImage?
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(avenSymbol: "square.on.square", size: 13).foregroundStyle(.secondary)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).frame(height: 30)
            ZStack {
                Color(nsColor: .textBackgroundColor)
                if let image {
                    GeometryReader { geometry in
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    }
                } else {
                    Image(avenSymbol: "globe", size: 28).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: BrowserShape.cornerRadius))
        .accessibilityHidden(true)
    }
}
