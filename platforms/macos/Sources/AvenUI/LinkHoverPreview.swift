import AppKit
import AvenBridge
import AvenKit
import SwiftUI

extension QuickViewHoverModifier {
    func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        let key: NSEvent.ModifierFlags
        switch self {
        case .shift: key = .shift
        case .option: key = .option
        case .control: key = .control
        case .command: key = .command
        case .off: return false
        }
        return flags.intersection([.shift, .option, .control, .command]) == key
    }
}

@MainActor
final class LinkHoverPreview: ObservableObject {
    struct Preview: Identifiable {
        let id = UUID()
        let url: URL
        let profile: UUID
        let anchor: NSPoint
        var page: AVPage?
        var failure: String?
    }

    @Published private(set) var preview: Preview?
    private let store: AvenStore
    private let preferences: () -> BrowserPreferences
    weak var coordinator: GlanceCoordinator?
    private weak var window: NSWindow?
    private var monitor: Any?
    private var dwell: Task<Void, Never>?
    private var target: HoverPreviewTarget?
    private var pointer: NSPoint?
    private var flags: NSEvent.ModifierFlags = []
    private var enabled = false
    private var expansionPress: (point: NSPoint, previewID: UUID)?

    init(store: AvenStore, preferences: (() -> BrowserPreferences)? = nil) {
        self.store = store
        self.preferences = preferences ?? { store.preferences }
    }

    func attach(to window: NSWindow?, observePointer: Bool = true) {
        guard self.window == nil, let window, store.engine != nil else { return }
        self.window = window
        window.acceptsMouseMovedEvents = true
        store.hoveredLinkChanged = { [weak self] tab, url in self?.linkChanged(tab: tab, url: url) }
        store.hoverPreviewChanged = { [weak self] in self?.objectWillChange.send() }
        store.hoverPreviewClosed = { [weak self] in self?.reset() }
        store.hoverPreviewRedirect = { [weak self] url, profile, canReopen in
            guard let self, let preview else { return }
            guard
                HoverPreviewTarget.canFollowRedirect(
                    assignedProfile: store.websiteProfile(for: url), requestedProfile: profile, canReopen: canReopen)
            else {
                reset()
                return
            }
            open(url, profile: profile, anchor: preview.anchor)
        }
        guard observePointer else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [
                .mouseMoved, .mouseEntered, .mouseExited, .flagsChanged, .keyDown,
                .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown,
            ]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true ? nil : event }
        }
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        if !value { reset() }
    }

    func detach() {
        reset()
        expansionPress = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window = nil
        store.hoveredLinkChanged = nil
        store.hoverPreviewChanged = nil
        store.hoverPreviewClosed = nil
        store.hoverPreviewRedirect = nil
    }

    func reset() {
        target = nil
        dismiss()
    }

    private func linkChanged(tab: UUID, url: URL?) {
        if url == nil, target?.tab != tab { return }
        if let target, target.tab == tab, target.url == url { return }
        reset()
        guard let window,
            let target = HoverPreviewTarget(tab: tab, url: url, overSource: pointerIsOver(tab, in: window))
        else { return }
        self.target = target
        update()
    }

    private func observeKeyDown(_ event: NSEvent) {
        guard event.keyCode == 53, !event.isARepeat, enabled, dwell != nil || preview != nil,
            let window, event.window === window, window.isKeyWindow, window.attachedSheet == nil,
            NSApp.modalWindow == nil, (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
            !store.shortcutRecording, (window as? AvenPopoverWindow)?.popoverRegion?.dismiss == nil
        else { return }
        reset()
    }

    func handle(_ event: NSEvent) -> Bool {
        if event.type == .keyDown {
            // A passive preview never takes the key from the focused control.
            observeKeyDown(event)
            return false
        }
        let location = event.windowNumber == window?.windowNumber ? event.locationInWindow : nil
        switch event.type {
        case .mouseMoved, .mouseEntered, .mouseExited:
            updatePointer(at: location, modifiers: event.modifierFlags)
        case .flagsChanged:
            updatePointer(at: pointer, modifiers: event.modifierFlags)
        case .leftMouseDown:
            if let location, let pointer, hypot(pointer.x - location.x, pointer.y - location.y) <= 2,
                canExpand(event.modifierFlags), let preview
            {
                expansionPress = (location, preview.id)
                return true
            }
            reset()
        case .leftMouseDragged where expansionPress != nil:
            reset()
            return true
        case .leftMouseUp:
            guard let press = expansionPress else { return false }
            expansionPress = nil
            if let location, hypot(press.point.x - location.x, press.point.y - location.y) <= 2,
                canExpand(event.modifierFlags), let preview, preview.id == press.previewID, let coordinator
            {
                // Transfer ownership before the small preview releases its page.
                if preview.page != nil { store.hoverPreviewPageID = nil }
                reset()
                coordinator.expandHoverPreview(preview)
            }
            return true
        default:
            reset()
        }
        return false
    }

    private func canExpand(_ flags: NSEvent.ModifierFlags) -> Bool {
        guard preview != nil, let coordinator, coordinator.quickView == nil, let target, let window,
            pointerIsOver(target.tab, in: window), preferences().quickViewShiftClick
        else { return false }
        let modifier = preferences().quickViewHoverModifier
        return QuickViewHoverModifier.shift.matches(flags)
            || (flags.contains(.shift) && modifier.matches(flags.subtracting(.shift)))
    }

    func updatePointer(at point: NSPoint?, modifiers: NSEvent.ModifierFlags) {
        pointer = point
        flags = modifiers
        update()
    }

    private func pointerIsOver(_ tab: UUID, in window: NSWindow) -> Bool {
        guard enabled, window.isKeyWindow, window.attachedSheet == nil, let pointer, store.visibleTabIDs.contains(tab),
            store.readerArticle?.tabID != tab, let native = store.pageForDisplay(tab)?.nativeView,
            native.window === window, let root = window.contentView,
            let hit = root.hitTest(root.superview?.convert(pointer, from: nil) ?? pointer)
        else { return false }
        return hit === native || hit.isDescendant(of: native)
    }

    private func update() {
        guard let target, let window, pointerIsOver(target.tab, in: window) else {
            reset()
            return
        }
        guard preview == nil else { return }
        guard preferences().quickViewHoverModifier.matches(flags) else {
            dismiss()
            return
        }
        guard dwell == nil else { return }
        dwell = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            dwell = nil
            guard let pointer, pointerIsOver(target.tab, in: window),
                preferences().quickViewHoverModifier.matches(flags),
                let profile = store.websiteProfile(for: target.url) ?? store.profile(forTab: target.tab)
            else { return }
            open(target.url, profile: profile, anchor: window.convertPoint(toScreen: pointer))
        }
    }

    private func open(_ url: URL, profile: UUID, anchor: NSPoint) {
        dismiss()
        guard store.isProfileAccessible(profile), let engine = store.engine else { return }
        let pending = Preview(url: url, profile: profile, anchor: anchor)
        let id = pending.id
        store.hoverPreviewPageID = id
        preview = pending
        let networkSpace = store.workspace.spaces.first(where: { $0.tabs.contains(where: { $0.id == target?.tab }) })?.id ?? store.space.id
        store.createNetworkPage(id.uuidString, profile: profile, space: networkSpace) { [weak self] page, failure in
            MainActor.assumeIsolated {
                guard let self, self.preview?.id == id, self.store.isProfileAccessible(profile) else {
                    engine.closePage(id.uuidString)
                    return
                }
                self.preview?.page = page
                self.preview?.failure = failure
                page?.loadLinkPreview(url)
                page?.setVisible(true)
            }
        }
    }

    private func dismiss() {
        dwell?.cancel()
        dwell = nil
        let id = store.hoverPreviewPageID
        store.hoverPreviewPageID = nil
        if preview != nil { preview = nil }
        if let id { store.engine?.closePage(id.uuidString) }
    }
}

struct LinkHoverPreviewCard: View {
    let preview: LinkHoverPreview.Preview
    let area: CGSize
    @State private var anchor: CGPoint?

    var body: some View {
        let width = min(348, max(0, area.width - 16))
        let height = min(204, max(0, area.height - 48))
        let cardHeight = height + 32
        let title = preview.page.flatMap { $0.title.isEmpty ? nil : $0.title } ?? preview.url.host ?? "Quick View"
        let position = anchor.map { point in
            CGPoint(
                x: min(max(point.x, width / 2 + 8), area.width - width / 2 - 8),
                y: point.y > cardHeight + 20
                    ? min(point.y - cardHeight / 2 - 16, area.height - cardHeight / 2 - 8)
                    : min(point.y + cardHeight / 2 + 16, area.height - cardHeight / 2 - 8))
        }
        ZStack(alignment: .topLeading) {
            QuickViewOrigin(screenPoint: preview.anchor) { if anchor != $0 { anchor = $0 } }
            if let position, width > 0, height > 0 {
                AvenPopoverSurface {
                    VStack(spacing: 0) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 32)
                        ZStack {
                            Color(nsColor: .textBackgroundColor)
                            if let failure = preview.failure ?? preview.page?.failure {
                                Text(failure).font(.caption).foregroundStyle(.secondary).padding(12)
                            } else if let page = preview.page {
                                PageHost(page: page, focused: false, acceptsInput: false)
                                    .frame(width: width, height: height)
                                    .accessibilityHidden(true)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .frame(width: width, height: height)
                        .clipped()
                    }
                    .frame(width: width)
                }
                .position(position)
            }
        }
        .allowsHitTesting(false)
    }
}
