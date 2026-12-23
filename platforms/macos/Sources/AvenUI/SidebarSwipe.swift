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
    var towardPrevious = false
    var previewingDownloads: Bool { librarySection == nil && previous == nil && towardPrevious }
    var committedSpace: UUID?

    init?(selection: UUID, spaces: [UUID], librarySection: LibrarySection? = nil) {
        guard let index = spaces.firstIndex(of: selection) else { return nil }
        source = selection
        self.librarySection = librarySection
        previous = librarySection == nil && index > 0 ? spaces[index - 1] : nil
        next = librarySection == nil && index + 1 < spaces.count ? spaces[index + 1] : nil
    }

    var panes: [UUID] {
        guard librarySection == nil else { return [source] }
        if towardPrevious { return previous.map { [$0, source] } ?? [source] }
        return next.map { [source, $0] } ?? [source]
    }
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

    func drawerFraction(amount: CGFloat, reduceMotion: Bool) -> CGFloat {
        let initial: CGFloat = librarySection == nil ? 0 : 1
        guard includesDrawer, !reduceMotion else { return initial }
        return min(1, max(0, initial + amount))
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
    // A hidden sidebar drops its view tree. Keep only the bounded pictures
    // with this window's session so reopening can use the same slide.
    let paneCache = SpacePaneCache()
    weak var paneSurface: SpacePaneSurface?
    private(set) var nativeDestination: UUID?
    var selectionAnimating = false

    func select(_ id: UUID, store: AvenStore, reduceMotion: Bool) {
        guard store.space.id != id else { store.selectSidebarSpace(id); return }
        if nativeDestination != nil { paneSurface?.finish() }
        if !reduceMotion, !selectionAnimating, swipe == nil, !store.isPrivate, store.librarySection == nil,
            let plan = SidebarSpaceSlide(from: store.space.id, to: id, in: store.presentationWorkspace.spaces),
            let paneSurface, paneSurface.start(plan)
        {
            selectionAnimating = true
            nativeDestination = id
        }
        store.selectSidebarSpace(id)
        if store.space.id != id { paneSurface?.finish() }
    }

    func didFinish(_ surface: SpacePaneSurface) {
        guard paneSurface === surface, nativeDestination != nil else { return }
        selectionAnimating = false
        nativeDestination = nil
        // Surface teardown may happen inside an AppKit layout pass.
        Task { @MainActor [weak self] in self?.objectWillChange.send() }
    }

    private var cancelledBySystem = false

    func begin(
        selection: UUID, spaces: [UUID], librarySection: LibrarySection? = nil, towardDownloads: Bool = false
    ) -> SidebarSwipe? {
        guard !selectionAnimating, swipe == nil,
            var swipe = SidebarSwipe(selection: selection, spaces: spaces, librarySection: librarySection)
        else {
            return nil
        }
        swipe.towardPrevious = towardDownloads
        cancelledBySystem = false
        progress.amount = 0
        self.swipe = swipe
        return swipe
    }

    @discardableResult
    func update(
        _ id: UUID, amount: CGFloat, phase: NSEvent.Phase = [], finished: Bool, store: AvenStore,
        reduceMotion: Bool = false
    ) -> Bool {
        guard var swipe, swipe.id == id, !swipe.finished else { return false }
        guard amount.isFinite else {
            store.diagnostics?.record(.invalidTransition)
            return false
        }
        guard store.presentationWorkspace.selectedSpaceID == (swipe.committedSpace ?? swipe.source),
            store.librarySection == swipe.librarySection
        else {
            cancel()
            return false
        }
        swipe.amount = min(1, max(-1, amount))
        swipe.finished = finished
        if phase.contains(.cancelled) { cancelledBySystem = true }
        let accepted = phase.contains(.ended)
        let opening =
            swipe.librarySection == nil && swipe.previous == nil
            && (accepted ? swipe.amount > 0 : finished && swipe.opensDrawer)
        let closing =
            swipe.librarySection != nil
            && (accepted ? swipe.amount < 0 : finished && swipe.closesDrawer)
        if !cancelledBySystem, swipe.committedSpace == nil, opening || closing {
            // Hand the current width and crossfade to the button transition on finger lift.
            if opening {
                LibraryView.openDownloads(store, reduceMotion: reduceMotion, swipe: self)
            } else {
                LibraryView.dismiss(store, reduceMotion: reduceMotion, swipe: self)
            }
            return true
        }
        if finished && (swipe.librarySection != nil || cancelledBySystem) {
            cancel()
            return true
        }
        // Only mount the destination on the active side. Rebuild once if a
        // reversal crosses the origin, never for samples within the same side.
        if swipe.librarySection == nil, swipe.amount != 0,
            swipe.towardPrevious != (swipe.amount > 0), !finished, swipe.committedSpace == nil
        {
            swipe.towardPrevious = swipe.amount > 0
            self.swipe = swipe
        }
        // Only the lightweight layout modifiers observe the continuous samples.
        progress.amount = swipe.amount
        // AppKit accepts the gesture before it finishes animating the sidebar.
        let acceptedSpace =
            accepted && !cancelledBySystem && swipe.committedSpace == nil && swipe.librarySection == nil
            ? (swipe.amount < 0 ? swipe.next : swipe.amount > 0 ? swipe.previous : nil) : nil
        if let acceptedSpace { swipe.committedSpace = acceptedSpace }
        if finished || acceptedSpace != nil {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.swipe = swipe
                if let acceptedSpace {
                    store.selectSidebarSpace(acceptedSpace)
                } else if swipe.committedSpace == nil && swipe.destination != swipe.source {
                    store.selectSidebarSpace(swipe.destination)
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
    var towardDownloads: Bool { x > 0 }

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
                    spaces: store.presentationWorkspace.spaces.map(\.id), librarySection: store.librarySection,
                    towardDownloads: axis.towardDownloads)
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
                if complete || self.session?.swipe?.id != swipe.id {
                    self.trackingID = nil
                    stop.pointee = true
                }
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
