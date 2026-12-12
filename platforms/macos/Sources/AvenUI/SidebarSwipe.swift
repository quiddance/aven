import AppKit
import AvenKit
import SwiftUI

struct SidebarSwipe: Equatable {
    let id = UUID()
    let source: UUID
    let librarySection: LibrarySection?
    let previous: UUID?
    let next: UUID?
    var amount: CGFloat = 0
    var finished = false
    var committedSpace: UUID?

    init?(selection: UUID, spaces: [UUID], librarySection: LibrarySection? = nil) {
        guard let index = spaces.firstIndex(of: selection) else { return nil }
        source = selection
        self.librarySection = librarySection
        previous = librarySection == nil && index > 0 ? spaces[index - 1] : nil
        next = librarySection == nil && index + 1 < spaces.count ? spaces[index + 1] : nil
    }

    var panes: [UUID] { librarySection == nil ? [previous, source, next].compactMap { $0 } : [source] }
    var includesDrawer: Bool { librarySection != nil || previous == nil }
    var opensDrawer: Bool { librarySection == nil && previous == nil && amount >= 0.5 }
    var closesDrawer: Bool { librarySection != nil && amount <= -0.5 }
    var destination: UUID {
        if let committedSpace { return committedSpace }
        if amount <= -0.5, let next { return next }
        if amount >= 0.5, let previous { return previous }
        return source
    }

    func offset(for space: UUID, width: CGFloat) -> CGFloat {
        offset(for: space, width: width, amount: amount)
    }

    func offset(for space: UUID, width: CGFloat, amount: CGFloat) -> CGFloat {
        guard librarySection == nil else { return 0 }
        let movement = previous == nil ? min(0, amount) : amount
        return (movement + (space == previous ? -1 : space == next ? 1 : 0)) * width
    }

    func panelOffset(drawer: Bool, width: CGFloat, amount: CGFloat) -> CGFloat {
        if librarySection != nil { return 0 }
        guard previous == nil else { return 0 }
        return (max(0, amount) - (drawer ? 1 : 0)) * width
    }
}

@MainActor
final class SidebarSwipeProgress: ObservableObject {
    @Published var amount: CGFloat = 0
}

@MainActor
final class SidebarSwipeSession: ObservableObject {
    @Published private(set) var swipe: SidebarSwipe?
    let progress = SidebarSwipeProgress()
    var selectionAnimating = false

    func begin(selection: UUID, spaces: [UUID], librarySection: LibrarySection? = nil) -> SidebarSwipe? {
        guard !selectionAnimating, swipe == nil,
            let swipe = SidebarSwipe(selection: selection, spaces: spaces, librarySection: librarySection)
        else {
            return nil
        }
        progress.amount = 0
        self.swipe = swipe
        return swipe
    }

    @discardableResult
    func update(
        _ id: UUID, amount: CGFloat, phase: NSEvent.Phase = [], finished: Bool, store: AvenStore,
        reduceMotion: Bool = false
    ) -> Bool {
        guard var swipe, swipe.id == id, !swipe.finished, amount.isFinite else { return false }
        guard store.presentationWorkspace.selectedSpaceID == (swipe.committedSpace ?? swipe.source),
            store.librarySection == swipe.librarySection
        else {
            cancel()
            return false
        }
        swipe.amount = min(1, max(-1, amount))
        swipe.finished = finished
        if swipe.librarySection != nil,
            (phase == .ended && swipe.amount < 0)
                || (finished && phase != .cancelled && swipe.closesDrawer)
        {
            // Retire the paging transaction before using the drawer's normal Back transition.
            cancel()
            LibraryView.dismiss(store, reduceMotion: reduceMotion)
            return true
        }
        // Only the lightweight offset modifiers observe the continuous samples.
        progress.amount = swipe.amount
        // AppKit accepts the gesture before it finishes animating the sidebar.
        let acceptedSpace =
            phase == .ended && swipe.committedSpace == nil && swipe.librarySection == nil
            ? (swipe.amount < 0 ? swipe.next : swipe.amount > 0 ? swipe.previous : nil) : nil
        if let acceptedSpace { swipe.committedSpace = acceptedSpace }
        if finished || acceptedSpace != nil {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.swipe = swipe
                if let acceptedSpace {
                    store.selectSpace(acceptedSpace)
                } else if swipe.committedSpace == nil {
                    if swipe.opensDrawer {
                        store.librarySection = .downloads
                    } else if swipe.destination != swipe.source {
                        store.selectSpace(swipe.destination)
                    }
                }
            }
        }
        return true
    }

    func cancel() {
        if swipe != nil { swipe = nil }
    }
}

struct SidebarSwipeAxis {
    private var horizontal: Bool?
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var ownsGesture = false

    mutating func accepts(_ event: NSEvent, canBegin: Bool) -> Bool {
        if event.phase.contains(.mayBegin) { self = Self() }
        if event.phase.contains(.began) {
            self = Self()
            ownsGesture = canBegin
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { ownsGesture = false }
        guard ownsGesture, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty,
            event.phase.contains(.began) || event.phase.contains(.changed)
        else { return false }
        if horizontal == nil {
            x += event.scrollingDeltaX
            y += event.scrollingDeltaY
            if max(abs(x), abs(y)) >= 3 {
                if abs(x) > abs(y) * 1.25 { horizontal = true } else if abs(y) > abs(x) * 1.25 { horizontal = false }
            }
        }
        return horizontal == true
    }
}

struct SidebarSwipeRegion: NSViewRepresentable {
    let store: AvenStore
    let session: SidebarSwipeSession
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> SwipeView { SwipeView() }
    func updateNSView(_ view: SwipeView, context: Context) {
        view.store = store
        view.session = session
        view.presentedSwipeID = session.swipe?.id
        view.enabled = enabled
        view.reduceMotion = reduceMotion
        if !enabled, session.swipe != nil {
            DispatchQueue.main.async { [weak view] in
                if view?.enabled == false { view?.cancel() }
            }
        }
    }
    static func dismantleNSView(_ view: SwipeView, coordinator: ()) { view.stop() }

    final class SwipeView: NSView {
        weak var store: AvenStore?
        var session: SidebarSwipeSession?
        var presentedSwipeID: UUID?
        var enabled = false
        var reduceMotion = false
        private var monitor: Any?
        private var axis = SidebarSwipeAxis()
        private var trackingID: UUID?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseDown]) {
                [weak self] event in
                guard let self else { return event }
                return self.consume(event)
            }
            NotificationCenter.default.addObserver(
                self, selector: #selector(cancel), name: NSWindow.didResignKeyNotification, object: window)
        }

        func consume(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window else { return event }
            if event.type == .keyDown || event.type == .leftMouseDown {
                let escape = event.type == .keyDown && event.keyCode == 53 && session?.swipe != nil
                cancel()
                return escape ? nil : event
            }
            guard enabled, !isHiddenOrHasHiddenAncestor, window.isKeyWindow, NSApp.isActive,
                window.attachedSheet == nil, NSEvent.pressedMouseButtons == 0,
                let store, let session
            else {
                cancel()
                return event
            }
            if window.firstResponder is NSTextView, store.librarySection == nil {
                cancel()
                return event
            }
            let begins = event.phase.contains(.began) || event.phase.contains(.mayBegin)
            let canBegin = begins && canBegin(at: event.locationInWindow)
            let accepts = axis.accepts(event, canBegin: canBegin)
            if begins && !canBegin { cancel() }
            // AppKit owns velocity, settling and edge resistance; never replay momentum as another Space.
            if session.swipe != nil { return nil }
            guard accepts, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
                let swipe = session.begin(
                    selection: store.presentationWorkspace.selectedSpaceID,
                    spaces: store.presentationWorkspace.spaces.map(\.id), librarySection: store.librarySection)
            else { return event }
            trackingID = swipe.id
            event.trackSwipeEvent(
                options: .clampGestureAmount,
                dampenAmountThresholdMin: swipe.librarySection != nil || swipe.next != nil ? -1 : 0,
                max: swipe.librarySection == nil ? 1 : 0
            ) { [weak self] amount, phase, complete, stop in
                guard let self, self.trackingID == swipe.id, self.enabled,
                    self.window?.isKeyWindow == true, self.window?.attachedSheet == nil,
                    let store = self.store,
                    self.session?.update(
                        swipe.id, amount: amount, phase: phase, finished: complete, store: store,
                        reduceMotion: self.reduceMotion)
                        == true
                else {
                    stop.pointee = true
                    return
                }
                if complete { self.trackingID = nil }
            }
            return nil
        }

        @objc func cancel() {
            trackingID = nil
            axis = SidebarSwipeAxis()
            session?.cancel()
        }

        func canBegin(at point: NSPoint) -> Bool {
            guard let window else { return false }
            if let editor = window.firstResponder as? NSTextView,
                editor.visibleRect.contains(editor.convert(point, from: nil))
            {
                return false
            }
            let location = convert(point, from: nil)
            return bounds.contains(location) && visibleRect.contains(location)
                && Self.horizontalScroller(at: point, in: window) == nil
        }

        static func horizontalScroller(at point: NSPoint, in window: NSWindow) -> NSScrollView? {
            guard let root = window.contentView else { return nil }
            // SwiftUI can hit-test at its host instead of the embedded scroll view.
            var pending = [root]
            while let view = pending.popLast() {
                let location = view.convert(point, from: nil)
                guard !view.isHidden, view.bounds.contains(location), view.visibleRect.contains(location) else {
                    continue
                }
                if let scroll = view as? NSScrollView,
                    scroll.hasHorizontalScroller
                        || (scroll.documentView?.frame.width ?? 0) > scroll.contentView.bounds.width + 0.5
                {
                    return scroll
                }
                pending.append(contentsOf: view.subviews)
            }
            return nil
        }
        func stop() {
            let id = trackingID ?? presentedSwipeID
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            trackingID = nil
            // Dismantling can run inside SwiftUI graph teardown; publish after it releases the graph.
            if let session, let id {
                DispatchQueue.main.async {
                    if session.swipe?.id == id { session.cancel() }
                }
            }
            axis = SidebarSwipeAxis()
        }
    }
}
