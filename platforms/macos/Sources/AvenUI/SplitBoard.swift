import AppKit
import AvenKit
import SwiftUI

struct SplitBoard: View {
    @ObservedObject var store: AvenStore
    let acceptsDrop: Bool
    var developerCapture: DeveloperCapture? = nil
    var cornerRadius: CGFloat = BrowserShape.cornerRadius
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var destination = UUID()
    @State private var vacantTile = UUID()
    @State private var hoveredPane: UUID?
    @State private var headerHeights: [UUID: CGFloat] = [:]
    @State private var resizing: SplitResizeSession?

    var body: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let frame = geometry.frame(in: .global)
            let ids = store.visibleTabIDs
            let split = store.space.activeSplit
            let layout = split?.layout
            let sizing = resizing?.sizing ?? split?.sizing
            let baseFrames = layout?.frames(in: bounds, sizing: sizing) ?? [bounds]
            let preview = drag.splitPreview
            let adding = store.commandBarAddsSplit && store.canAddSplit
            let order = preview?.ids ?? (adding ? ids + [vacantTile] : ids)
            let planned = preview?.layout ?? (adding ? .automatic(tileCount: order.count) : layout)
            let plannedSizing = preview != nil || adding ? preview?.sizing : sizing
            let frames = planned?.frames(in: bounds, sizing: plannedSizing) ?? [bounds]
            let paneControlsBottom = layout == nil ? 0 : SplitTileControls.bottomInset
            let splitAnimation = reduceMotion ? nil : Animation.easeOut(duration: 0.16)
            ZStack(alignment: .topLeading) {
                if order.count == 1, let id = order.first {
                    tile(id, layout: planned, index: 0, width: bounds.width, readerInset: paneControlsBottom)
                        .frame(width: bounds.width, height: bounds.height)
                        .animation(nil, value: id)
                } else {
                    ForEach(order, id: \.self) { id in
                        if let index = order.firstIndex(of: id) {
                            let slot = frames[index]
                            tile(id, layout: planned, index: index, width: slot.width, readerInset: paneControlsBottom)
                                .frame(width: slot.width, height: slot.height)
                                .position(x: slot.midX, y: slot.midY)
                                .animation(splitAnimation, value: order)
                                .animation(splitAnimation, value: planned)
                        }
                    }
                }
                if let layout {
                    SplitPaneHover(panes: Dictionary(uniqueKeysWithValues: zip(ids, baseFrames))) { hoveredPane = $0 }
                        .frame(width: bounds.width, height: bounds.height)
                    ForEach(ids, id: \.self) { id in
                        if let index = ids.firstIndex(of: id) {
                            let slot = baseFrames[index]
                            let absolute = slot.offsetBy(dx: frame.minX, dy: frame.minY)
                            let visible =
                                hoveredPane == id && drag.tabID == nil && !store.commandBarPresented
                                && acceptsDrop
                            let controlsY =
                                store.tab(id)?.folioID != nil
                                ? FolioPane.headerHeight / 2
                                : (headerHeights[id] ?? 0) + SplitTileControls.centerInset
                            SplitTileControls(id: id, frame: absolute, layout: layout, store: store, visible: visible)
                                .frame(width: SplitTileControls.size.width, height: SplitTileControls.size.height)
                                .position(x: slot.midX, y: slot.minY + controlsY)
                                .zIndex(1)
                                .opacity(visible ? 1 : 0)
                                .accessibilityHidden(!visible)
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: visible)
                        }
                    }
                }
                if let split, preview == nil, !adding, acceptsDrop, drag.tabID == nil,
                    !store.commandBarPresented, store.browsingContentVisible
                {
                    ForEach(split.layout.dividers(in: bounds, sizing: sizing)) { divider in
                        SplitResizeHandle(
                            split: split, divider: divider,
                            value: (sizing ?? .defaults(for: split.layout))[keyPath: divider.fraction],
                            changed: { resize(split, divider: divider, translation: $0) },
                            finished: { finishResize(divider.id, cancelled: $0) },
                            adjusted: { delta in
                                resize(split, divider: divider, translation: delta)
                                finishResize(divider.id, cancelled: false, restoreFocus: false)
                            }
                        )
                        .frame(width: divider.frame.width, height: divider.frame.height)
                        .position(x: divider.frame.midX, y: divider.frame.midY)
                        .zIndex(2)
                    }
                }
            }
            .frame(width: bounds.width, height: bounds.height)
            .onPreferenceChange(DeveloperHeaderHeightKey.self) { headerHeights = $0 }
            .onAppear { register(frame) }
            .onChange(of: frame) { _, frame in register(frame) }
            .onChange(of: acceptsDrop) { register(frame) }
            .onChange(of: acceptsDrop) { if !acceptsDrop { resizing = nil } }
            .onChange(of: split?.id) { resizing = nil }
            .onChange(of: split?.tabIDs) { resizing = nil }
            .onChange(of: geometry.size) { resizing = nil }
            .onChange(of: store.space.id) { register(frame) }
            .onChange(of: layout == nil) { _, singlePane in
                if singlePane { hoveredPane = nil }
            }
            .onChange(of: layout) { resizing = nil }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                resizing = nil
            }
        }
        .onDisappear {
            resizing = nil
            drag.remove(destination)
        }
    }

    private func resize(_ split: AvenSplit, divider: SplitDivider, translation: CGFloat) {
        guard store.space.activeSplit == split else { resizing = nil; return }
        var session = resizing ?? SplitResizeSession(split: split, divider: divider)
        guard session.divider.id == divider.id else { return }
        if !translation.isFinite { store.diagnostics?.record(.invalidLayout) }
        let snapped = session.update(translation: translation)
        resizing = session
        if snapped { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted) }
    }

    private func finishResize(_ divider: SplitDivider.ID, cancelled: Bool, restoreFocus: Bool = true) {
        guard let session = resizing, session.divider.id == divider else { return }
        if !cancelled, store.space.activeSplit == session.split {
            store.resizeSplit(session.split.id, sizing: session.sizing)
        }
        resizing = nil
        if restoreFocus
            || (session.split.layout == .grid && divider == .primary
                && session.sizing.normalized(for: .grid) == nil)
        {
            store.selectedPage?.focus()
        }
    }

    @ViewBuilder private func tile(
        _ id: UUID, layout: SplitLayout?, index: Int, width: CGFloat, readerInset: CGFloat
    ) -> some View {
        if id == vacantTile {
            placeholder("Add a Tab")
        } else if id == drag.tabID && (drag.splitPreview != nil || drag.isSplitSource) {
            placeholder(dropTitle(layout: layout, index: index), dropping: true)
        } else if let folio = store.tab(id)?.folioID, let library = store.folios {
            FolioPane(store: store, library: library, id: folio, tabID: id)
                .transition(.identity)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if store.selectedTab?.id != id { store.selectTab(id) }
                    })
        } else {
            page(id, width: width, readerInset: readerInset)
        }
    }

    private func page(_ id: UUID, width: CGFloat, readerInset: CGFloat) -> some View {
        BrowserPane(cornerRadius: cornerRadius) {
            if let developerCapture, store.developerMode(for: id) {
                DeveloperToolbar(store: store, tabID: id, capture: developerCapture)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: DeveloperHeaderHeightKey.self, value: [id: geometry.size.height])
                        }
                    }
            }
        } content: {
            let page = store.pageForDisplay(id)
            ZStack(alignment: .top) {
                if let article = store.readerArticle, article.tabID == id {
                    let sourceInset =
                        readerInset == 0 && store.sidebarPosition == .right
                        ? max(0, WindowControlsPanel<EmptyView>.compactWidth - ReaderView.columnInset(in: width)) : 0
                    ReaderView(article: article, topInset: readerInset, sourceInset: sourceInset) {
                        store.closeReader()
                    }
                    .id(article.sourceURL)
                } else {
                    let picker = store.sitePicker.flatMap { $0.tab == id && store.selectedTab?.id == id ? $0 : nil }
                    let selecting =
                        picker != nil
                        || (developerCapture != nil && store.selectingScreenshotRegion && store.selectedTab?.id == id)
                    PageHost(
                        page: page,
                        retainedPages: store.space.activeSplit == nil ? store.pagesForTabSwitching : [],
                        focused: store.space.selectedTabID == id && !store.commandBarPresented && !selecting,
                        acceptsInput: !selecting, rounded: false
                    )
                    if let failure = page?.failureNotice { Text(failure).padding(20).background(.regularMaterial) }
                    if let picker, let page {
                        SitePickerOverlay(store: store, page: page, session: picker)
                            .id(ObjectIdentifier(picker))
                    } else if let developerCapture, let page, selecting {
                        RegionCaptureOverlay(page: page) { bounds in
                            guard store.selectingScreenshotRegion else { return }
                            developerCapture.capture(page: page, bounds: bounds, store: store)
                        } cancel: {
                            store.selectingScreenshotRegion = false
                            page.focus()
                        }
                    }
                    if let developerCapture, let page, store.developerMode(for: id), store.selectedTab?.id == id {
                        RegionCaptureMenu(page: page, tabID: id, store: store, capture: developerCapture)
                    }
                    if page == nil, store.pages[id] != nil {
                        Text("This tab is showing in another window.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                let showStatus = store.readerArticle?.tabID != id && page?.failure == nil
                PageStatusControls(
                    loading: showStatus && (page?.loading ?? (store.pages[id] == nil)),
                    progress: page?.loadingProgress ?? 0,
                    load: showStatus && page != nil ? store.pageLoad(for: id) : nil
                ) {
                    if store.spaceVPN.available, store.space.selectedTabID == id,
                        !store.commandBarPresented, !store.selectingPageContent
                    {
                        VPNButton(store: store, vpn: store.spaceVPN)
                    }
                }
                .padding(
                    .top,
                    store.findPresented
                        ? PageFindBar.topInset(for: store) + PageFindBar.height
                        : (width < 300 ? readerInset : 0))
            }
        }
        .overlay {
            if store.space.activeSplit != nil, store.space.selectedTabID == id {
                let outline = RoundedRectangle(cornerRadius: cornerRadius)
                outline.strokeBorder(.black.opacity(0.7), lineWidth: 4)
                    .overlay { outline.inset(by: 1).strokeBorder(.tint, lineWidth: 2) }
                    .allowsHitTesting(false)
            }
        }
    }

    private func dropTitle(layout: SplitLayout?, index: Int) -> String {
        switch layout {
        case .sideBySide: return index == 0 ? "Drop Tab on Left" : "Drop Tab on Right"
        case .stacked: return index == 0 ? "Drop Tab Above" : "Drop Tab Below"
        default: return "Drop Tab Here"
        }
    }

    private func placeholder(_ title: String, dropping: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: BrowserShape.cornerRadius)
        let style = dropping ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
        return shape.fill(style.opacity(0.06))
            .overlay {
                shape.strokeBorder(
                    style.opacity(dropping ? 0.55 : 0.3), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
            }
            .overlay {
                Label(title, avenSymbol: "rectangle.dashed").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
    }

    private func register(_ frame: CGRect) {
        guard acceptsDrop else { drag.remove(destination); return }
        let store = store
        let plan = { [weak drag] (id: UUID, point: CGPoint) -> SplitDropPreview? in
            guard store.librarySection == nil, !store.commandBarPresented,
                store.space.tabs.contains(where: { $0.id == id }),
                drag?.isSplitSource == true || store.space.split(containing: id) == nil
            else { return nil }
            return SplitGeometry.preview(
                moving: id, at: point, in: frame, ids: store.visibleTabIDs, layout: store.space.splitLayout,
                sizing: store.space.activeSplit?.sizing)
        }
        drag.register(destination, frame: frame, priority: -1, accepts: { plan($0, $1) != nil }, split: plan) {
            _, _ in
        }
    }
}

struct DeveloperHeaderHeightKey: PreferenceKey {
    static let defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct SplitPaneHover: NSViewRepresentable {
    let panes: [UUID: CGRect]
    let changed: (UUID?) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.changed = changed
        if view.panes != panes {
            view.panes = panes
            DispatchQueue.main.async { [weak view] in view?.refresh() }
        }
    }

    static func dismantleNSView(_ view: TrackingView, coordinator: ()) { view.stop() }

    final class TrackingView: NSView {
        var panes: [UUID: CGRect] = [:]
        var changed: ((UUID?) -> Void)?
        private var pointer: NSPoint?
        private var hovered: UUID?
        private var tracking: NSTrackingArea?
        private var monitor: Any?
        private var focusObservers: [NSObjectProtocol] = []

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            window.acceptsMouseMovedEvents = true
            focusObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.windowFocusChanged() }
                }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseUp]) {
                [weak self, weak window] event in
                if let window, event.windowNumber == window.windowNumber { self?.sample(event.locationInWindow) }
                return event
            }
            DispatchQueue.main.async { [weak self] in self?.windowFocusChanged() }
        }

        // AppKit can still send tracking transitions to a window that ignores physical mouse input.
        override func mouseEntered(with event: NSEvent) {
            if window?.ignoresMouseEvents == false { sample(event.locationInWindow) }
        }

        override func mouseExited(with event: NSEvent) {
            if window?.ignoresMouseEvents == false { sample(nil) }
        }

        private func windowFocusChanged() {
            let point = window.flatMap {
                $0.isKeyWindow && !$0.ignoresMouseEvents ? $0.mouseLocationOutsideOfEventStream : nil
            }
            sample(point)
        }

        private func sample(_ point: NSPoint?) {
            pointer = point
            refresh()
        }

        func refresh() {
            let pane = pointer.flatMap { point -> UUID? in
                guard window?.isKeyWindow == true else { return nil }
                let location = convert(point, from: nil)
                return panes.first { $0.value.contains(location) }?.key
            }
            if pane != hovered { hovered = pane; changed?(pane) }
        }

        func stop() {
            focusObservers.forEach(NotificationCenter.default.removeObserver)
            focusObservers = []
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pointer = nil
            hovered = nil
        }
    }
}

struct SplitTileControls: NSViewRepresentable {
    static let size = CGSize(width: 73, height: 25)
    static let centerInset: CGFloat = 19
    static let bottomInset = centerInset + size.height / 2
    static let gripOffset: CGFloat = -23

    let id: UUID
    let frame: CGRect
    let layout: SplitLayout
    let store: AvenStore
    let visible: Bool
    @EnvironmentObject private var drag: TabDragSession

    func makeNSView(context: Context) -> ControlStrip { ControlStrip() }

    func updateNSView(_ view: ControlStrip, context: Context) {
        view.store = store
        view.tabID = id
        view.acceptsPointer = visible
        view.grip.tabID = id
        view.grip.tileFrame = frame
        view.grip.drag = drag
        view.updateLayouts(layout)
    }

    final class ControlStrip: NSView {
        let grip = Grip(frame: NSRect(x: 2, y: 2, width: 23, height: 21))
        weak var store: AvenStore?
        var tabID: UUID?
        var acceptsPointer = false
        private var layout: SplitLayout?

        override func hitTest(_ point: NSPoint) -> NSView? {
            acceptsPointer ? super.hitTest(point) : nil
        }

        init() {
            super.init(frame: NSRect(origin: .zero, size: SplitTileControls.size))
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.withAlphaComponent(0.83).cgColor
            layer?.cornerRadius = 6

            grip.configure(symbol: "line.3.horizontal", title: "Rearrange Split Tile")
            grip.toolTip = "Drag to Rearrange. Click for Layouts."
            grip.target = self
            grip.action = #selector(showLayouts)
            addSubview(grip)

            let unsplit = TileButton(frame: NSRect(x: 27, y: 2, width: 21, height: 21))
            unsplit.configure(symbol: "rectangle.on.rectangle", title: "Unsplit Tile")
            unsplit.target = self
            unsplit.action = #selector(unsplitTile)
            addSubview(unsplit)

            let close = TileButton(frame: NSRect(x: 50, y: 2, width: 21, height: 21))
            close.configure(symbol: "xmark", title: "Close Tile")
            close.target = self
            close.action = #selector(closeTile)
            addSubview(close)
        }

        required init?(coder: NSCoder) { nil }

        func updateLayouts(_ layout: SplitLayout) {
            guard self.layout != layout else { return }
            self.layout = layout
            let menu = NSMenu()
            for option in SplitLayout.allCases where option.tileCount == layout.tileCount {
                let item = NSMenuItem(title: option.title, action: #selector(applyLayout(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = option.rawValue
                item.state = option == layout ? .on : .off
                menu.addItem(item)
            }
            grip.menu = menu
        }

        @objc private func showLayouts() { grip.menu?.popUp(positioning: nil, at: .zero, in: grip) }

        @objc private func applyLayout(_ item: NSMenuItem) {
            guard let store, let focus = store.selectedTab?.id,
                let name = item.representedObject as? String, let layout = SplitLayout(rawValue: name)
            else { return }
            store.applySplit(store.visibleTabIDs, layout: layout, focus: focus)
        }

        @objc private func unsplitTile() { if let tabID { store?.unsplitTab(tabID) } }
        @objc private func closeTile() { if let tabID { store?.closeTab(tabID) } }
    }

    class TileButton: NSButton {
        private var hover: NSTrackingArea?

        func configure(symbol: String, title: String) {
            image = AvenIcon.image(symbol, size: 10, bold: true)
            imagePosition = .imageOnly
            isBordered = false
            contentTintColor = .white.withAlphaComponent(0.85)
            toolTip = title
            setAccessibilityLabel(title)
            wantsLayer = true
            layer?.cornerRadius = 4
        }

        override func updateTrackingAreas() {
            if let hover { removeTrackingArea(hover) }
            let area = NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                owner: self, userInfo: nil)
            addTrackingArea(area)
            hover = area
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        }
        override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }
    }

    final class Grip: TileButton {
        weak var drag: TabDragSession?
        var tabID: UUID?
        var tileFrame = CGRect.zero
        private var start: CGPoint?
        private var dragging = false

        override func mouseDown(with event: NSEvent) {
            start = TabDragSession.pointerLocation(event)
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let point = TabDragSession.pointerLocation(event), let tabID else { return }
            guard dragging || hypot(point.x - start.x, point.y - start.y) >= 5 else { return }
            dragging = true
            drag?.update(tabID, at: point, startingAt: start, sourceFrame: tileFrame, fromSplit: true)
        }

        override func mouseUp(with event: NSEvent) {
            if dragging {
                if drag?.tabID == tabID {
                    mouseDragged(with: event)
                    drag?.finish()
                }
            } else if start != nil {
                performClick(nil)
            }
            start = nil
            dragging = false
        }

    }
}
