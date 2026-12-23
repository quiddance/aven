import AppKit
import AvenKit
import SwiftUI

@MainActor
final class TabDragPointer: ObservableObject {
    @Published private(set) var location = CGPoint.zero
    func move(to point: CGPoint) {
        if location != point { location = point }
    }
}

@MainActor
final class TabDragSession: ObservableObject {
    enum DropCue: Equatable {
        case area(UUID)
        case splitRow(SidebarSplitDrop)
        case splitTiles(SplitLayout, [UUID])
        case insertion(space: UUID, placement: AvenKit.TabPlacement, before: UUID?, groupWith: UUID?)
    }
    struct Destination {
        let hitFrame: CGRect
        let origin: TabListOrigin?
        let viewport: CGRect?

        @MainActor var frame: CGRect {
            let rect = origin?.global(hitFrame) ?? hitFrame
            return viewport.map { rect.intersection($0) } ?? rect
        }
        let priority: Int
        let isSidebar: Bool
        let accepts: ((UUID, CGPoint) -> Bool)?
        let split: ((UUID, CGPoint) -> SplitDropPreview?)?
        let essentialWidth: CGFloat?
        let insertion: ((UUID, CGPoint) -> CGRect?)?
        let cue: ((UUID, CGPoint) -> DropCue?)?
        let receive: (UUID, CGPoint) -> Void
    }
    @Published private(set) var tabID: UUID?
    @Published private(set) var tabIDs = [UUID]()
    func movingIDs(for id: UUID) -> [UUID] { tabIDs.contains(id) ? tabIDs : [id] }
    func contains(_ id: UUID) -> Bool { tabIDs.contains(id) }
    private(set) var sourceWidth: CGFloat = 220
    private(set) var isSplitSource = false
    private(set) var modifiers: NSEvent.ModifierFlags = []
    var detachSplit: ((UUID) -> Void)?
    var joinSplit: ((UUID, SidebarSplitDrop) -> Void)?
    var placeSplit: ((UUID, SplitDropPreview) -> Void)?
    @Published private(set) var splitPreview: SplitDropPreview?
    @Published private(set) var sidebarSplit: SidebarSplitDrop?
    private(set) var grabOffset = CGPoint.zero
    let pointer = TabDragPointer()
    var location: CGPoint { pointer.location }
    @Published private(set) var targetID: UUID?
    @Published private(set) var essentialWidth: CGFloat?
    @Published private(set) var insertionFrame: CGRect?
    @Published private(set) var finishing = false
    var hapticFeedback: (() -> Void)?
    private var lastCue: DropCue?
    private var registered: [UUID: Destination] = [:]
    var destinations: [UUID: Destination] { registered.filter { !$0.value.frame.isEmpty } }
    private var escapeMonitor: Any?
    private var cancelled = false
    weak var windowDrag: TabWindowDrag?
    @Published var outsideWindow = false

    func register(
        _ id: UUID, frame: CGRect, priority: Int, isSidebar: Bool = false, essentialWidth: CGFloat? = nil,
        origin: TabListOrigin? = nil, viewport: CGRect? = nil,
        accepts: ((UUID, CGPoint) -> Bool)? = nil,
        split: ((UUID, CGPoint) -> SplitDropPreview?)? = nil,
        insertion: ((UUID, CGPoint) -> CGRect?)? = nil, cue: ((UUID, CGPoint) -> DropCue?)? = nil,
        receive: @escaping (UUID, CGPoint) -> Void
    ) {
        registered[id] = Destination(
            hitFrame: frame, origin: origin, viewport: viewport, priority: priority, isSidebar: isSidebar,
            accepts: accepts, split: split,
            essentialWidth: essentialWidth, insertion: insertion, cue: cue,
            receive: receive)
        updateTarget()
    }
    func remove(_ id: UUID) { registered.removeValue(forKey: id); updateTarget() }
    var imageOrigin: CGPoint {
        if let size = splitPreview?.frame.size {
            return CGPoint(x: location.x - size.width / 2, y: location.y - min(18, size.height / 2))
        }
        if isSplitSource { return CGPoint(x: location.x - 110, y: location.y - 18) }
        return CGPoint(x: location.x - grabOffset.x, y: location.y - grabOffset.y)
    }

    func update(
        _ id: UUID, at point: CGPoint, startingAt start: CGPoint, sourceFrame: CGRect, fromSplit: Bool = false,
        tabs: [UUID] = [], modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags
    ) {
        guard !cancelled, !finishing else { return }
        if tabID != nil, location == point, self.modifiers == modifiers { return }
        if tabID == nil {
            sourceWidth = fromSplit ? 220 : sourceFrame.width
            isSplitSource = fromSplit
            grabOffset = CGPoint(x: start.x - sourceFrame.minX, y: start.y - sourceFrame.minY)
            tabID = id
            tabIDs = tabs.contains(id) ? tabs : [id]
            let window = NSApp?.keyWindow
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: [
                .keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged,
            ]) {
                [weak self, weak window] event in
                guard let self else { return event }
                if event.type == .flagsChanged {
                    self.modifiers = event.modifierFlags
                    self.updateTarget()
                    return event
                }
                if self.cancelled && event.type == .leftMouseDown {
                    self.reset(); return event
                }
                // Keep the drag through mouse-up even when its row or grip hides.
                if let window, event.window === window, let tab = self.tabID,
                    event.type == .leftMouseDragged || event.type == .leftMouseUp,
                    let point = Self.pointerLocation(event)
                {
                    self.update(
                        tab, at: point, startingAt: start, sourceFrame: sourceFrame, fromSplit: fromSplit,
                        modifiers: event.modifierFlags)
                    if event.type == .leftMouseUp { self.finish() }
                    return event
                }
                guard self.tabID != nil, event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1B}" else {
                    return event
                }
                self.cancel(); return nil
            }
        }
        self.modifiers = modifiers
        pointer.move(to: point)
        updateTarget()
        windowDrag?.update(id, at: point)
    }
    static func pointerLocation(_ event: NSEvent) -> CGPoint? {
        guard let root = event.window?.contentView else { return nil }
        let local = root.convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x, y: root.isFlipped ? local.y : root.bounds.height - local.y)
    }

    fileprivate func updateTarget() {
        guard tabID != nil, !finishing else { return }
        let destinations = registered
        let overSidebar = destinations.values.contains { $0.isSidebar && $0.frame.contains(location) }
        let next = tabID.flatMap { tab in
            destinations.filter { _, destination in
                destination.frame.contains(location) && !destination.frame.isEmpty
                    && (!overSidebar || destination.split == nil)
                    && (tabIDs.count <= 1 || destination.split == nil)
                    && (destination.accepts?(tab, location) ?? true)
            }.min {
                let lhs = $0.value, rhs = $1.value
                let a = lhs.frame.width * lhs.frame.height, b = rhs.frame.width * rhs.frame.height
                return lhs.priority == rhs.priority ? a < b : lhs.priority > rhs.priority
            }?.key
        }
        if targetID != next { targetID = next }
        let width = next.flatMap { destinations[$0]?.essentialWidth }
        if essentialWidth != width { essentialWidth = width }
        let line = tabID.flatMap { tab in next.flatMap { destinations[$0]?.insertion?(tab, location) } }
        if insertionFrame != line { insertionFrame = line }
        let preview = tabID.flatMap { tab in next.flatMap { destinations[$0]?.split?(tab, location) } }
        if splitPreview != preview { splitPreview = preview }
        let cue: DropCue?
        if let preview {
            cue = .splitTiles(preview.layout, preview.ids)
        } else if let next, let moving = tabID {
            if let resolve = destinations[next]?.cue { cue = resolve(moving, location) } else { cue = .area(next) }
        } else {
            cue = nil
        }
        let row: SidebarSplitDrop?
        if case .splitRow(let plan) = cue { row = plan } else { row = nil }
        if sidebarSplit != row { sidebarSplit = row }
        if cue != lastCue {
            lastCue = cue
            if cue != nil { hapticFeedback?() }
        }
    }
    func finish() {
        guard !finishing else { return }
        updateTarget()
        if outsideWindow, let action = windowDrag?.drop() {
            reset()
            DispatchQueue.main.async(execute: action)
            return
        }
        guard let tab = tabID, let destination = targetID.flatMap({ destinations[$0] }) else { reset(); return }
        let released = location
        let releaseOrigin = destination.origin?.point ?? .zero
        let detach = isSplitSource && destination.split == nil
        let split = splitPreview
        let row = sidebarSplit
        let moving = tabIDs
        finishing = true
        // Hide the drag image, retaining the insertion preview until the model catches up.
        DispatchQueue.main.async {
            guard self.finishing else { return }
            // Preserve the release point in the row's coordinates even if
            // momentum moves the document before the queued model update.
            let origin = destination.origin?.point ?? .zero
            let point = CGPoint(x: released.x + origin.x - releaseOrigin.x, y: released.y + origin.y - releaseOrigin.y)
            guard destination.accepts?(tab, point) ?? true else { self.reset(); return }
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.reset()
                self.tabIDs = moving
                self.isSplitSource = detach
                if detach { self.detachSplit?(tab) }
                if let split, let place = self.placeSplit {
                    place(tab, split)
                } else if let row, let join = self.joinSplit {
                    join(tab, row)
                } else {
                    destination.receive(tab, point)
                }
                self.isSplitSource = false
                self.tabIDs = []
            }
        }
    }
    func cancel() {
        windowDrag?.cancel()
        outsideWindow = false
        if tabID != nil { cancelled = true }
        tabID = nil; targetID = nil; essentialWidth = nil; insertionFrame = nil; finishing = false
        tabIDs = []
        splitPreview = nil; sidebarSplit = nil; isSplitSource = false; lastCue = nil
    }
    private func reset() {
        windowDrag?.cancel()
        outsideWindow = false
        cancelled = false; tabID = nil; targetID = nil; essentialWidth = nil; insertionFrame = nil; finishing = false
        tabIDs = []
        splitPreview = nil; sidebarSplit = nil; isSplitSource = false; lastCue = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }
    deinit { if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) } }

    func incomingTab(_ id: UUID, at point: CGPoint?) -> UUID? {
        guard tabID == nil else { return nil }
        guard let point else {
            if insertionFrame != nil { insertionFrame = nil }
            return nil
        }
        let matches = destinations.values.filter { $0.frame.contains(point) }.sorted { $0.priority > $1.priority }
        for target in matches {
            if case .insertion(_, .tabs, let before, _) = target.cue?(id, point) {
                let line = target.insertion?(id, point)
                if insertionFrame != line { insertionFrame = line }
                return before
            }
        }
        if insertionFrame != nil { insertionFrame = nil }
        return nil
    }
}

// Rows keep their document coordinates while the list scrolls. Read the
// current translation at the point of use, including for cross-window drops.
@MainActor
final class TabListOrigin {
    let id = UUID()
    var point = CGPoint.zero

    func global(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: point.x, dy: point.y)
    }
}

private struct TabListOriginKey: EnvironmentKey { static let defaultValue: TabListOrigin? = nil }

extension EnvironmentValues {
    var tabListOrigin: TabListOrigin? {
        get { self[TabListOriginKey.self] }
        set { self[TabListOriginKey.self] = newValue }
    }
}

struct TabListGeometry: ViewModifier {
    @EnvironmentObject private var drag: TabDragSession
    @State private var origin = TabListOrigin()

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: origin.id)
            .environment(\.tabListOrigin, origin)
            .onGeometryChange(for: CGPoint.self) {
                $0.frame(in: .global).origin
            } action: { point in
                origin.point = point
                drag.updateTarget()
            }
    }
}

private struct TabDropBounds: EnvironmentKey { static let defaultValue: CGRect? = nil }
extension EnvironmentValues {
    var tabDropBounds: CGRect? {
        get { self[TabDropBounds.self] }
        set { self[TabDropBounds.self] = newValue }
    }
}

struct TabDragSource: ViewModifier {
    let id: UUID
    var enabled = true
    var selection: [UUID] = []
    var mutesSource = true
    var resolveSource: ((CGPoint, CGRect) -> (id: UUID, selection: [UUID], fromSplit: Bool))?
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.tabListOrigin) private var origin
    private var frame: CGRect { origin?.global(sourceFrame.rect) ?? sourceFrame.rect }
    // Keep measurement writes out of SwiftUI state updates. Only a gesture reads this value.
    private final class SourceFrame { var rect = CGRect.zero }
    @State private var sourceFrame = SourceFrame()
    func body(content: Content) -> some View {
        let tracksFrame = dropEnabled
        let list = origin?.id
        return content.opacity(enabled && mutesSource && drag.contains(id) ? 0.35 : 1)
            .accessibilityHidden(mutesSource && drag.contains(id))
            .onGeometryChange(for: CGRect.self) { geometry in
                tracksFrame ? geometry.frame(in: list.map { .named($0) } ?? .global) : .zero
            } action: {
                sourceFrame.rect = $0
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .onChanged(update)
                    .onEnded { value in
                        guard drag.tabID == source(value).id else { return }
                        update(value)
                        drag.finish()
                    }, including: enabled && dropEnabled ? .all : .none)
    }

    private func update(_ value: DragGesture.Value) {
        let source = source(value)
        drag.update(
            source.id, at: value.location, startingAt: value.startLocation, sourceFrame: frame,
            fromSplit: source.fromSplit, tabs: source.selection)
    }
    private func source(_ value: DragGesture.Value) -> (id: UUID, selection: [UUID], fromSplit: Bool) {
        resolveSource?(value.startLocation, frame) ?? (id, selection, false)
    }
}

struct TabDragOverlay: View {
    @ObservedObject var store: AvenStore
    @EnvironmentObject private var drag: TabDragSession
    var body: some View {
        TabDragImageLayer(store: store, drag: drag, pointer: drag.pointer)
    }
}

private struct TabDragImageLayer: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var drag: TabDragSession
    @ObservedObject var pointer: TabDragPointer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geometry in
            if !drag.finishing, !drag.outsideWindow, let id = drag.tabID, let tab = store.tabForDisplay(id) {
                let tile = drag.splitPreview?.frame.size
                let joining = drag.sidebarSplit != nil
                let size =
                    tile
                    ?? (joining
                        ? CGSize(width: 30, height: 27)
                        : CGSize(
                            width: drag.essentialWidth ?? max(220, drag.sourceWidth),
                            height: drag.essentialWidth == nil ? 37 : 52))
                ZStack {
                    if tile != nil {
                        ZStack {
                            RoundedRectangle(cornerRadius: BrowserShape.cornerRadius).fill(.regularMaterial)
                            if let page = store.pages[id] {
                                PageHost(page: page, focused: false).id(page.identifier)
                            } else {
                                ProgressView()
                            }
                        }.transition(.opacity)
                    } else if joining {
                        TabFavicon(tab: tab, store: store).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.regularMaterial)
                            .transition(.opacity)
                    } else if !drag.isSplitSource,
                        let group = store.space(containingTab: id)?.split(containing: id)
                    {
                        SplitSidebarStrip(tabIDs: group.tabIDs, store: store)
                            .background(.regularMaterial)
                    } else {
                        tabImage(tab).transition(.opacity)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: BrowserShape.cornerRadius))
                .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                .overlay(alignment: .topTrailing) {
                    if drag.tabIDs.count > 1 {
                        Text("\(drag.tabIDs.count)").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(nsColor: .windowBackgroundColor)).padding(.horizontal, 7).padding(
                                .vertical, 3
                            )
                            .background(Color.primary, in: RoundedRectangle(cornerRadius: 8))
                            .offset(x: 5, y: -7)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: tile)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: joining)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: drag.essentialWidth
                )
                .offset(
                    x: (joining ? drag.location.x - 15 : drag.imageOrigin.x) - geometry.frame(in: .global).minX,
                    y: (joining ? drag.location.y - 35 : drag.imageOrigin.y) - geometry.frame(in: .global).minY)
            }
            if let line = drag.insertionFrame {
                Rectangle().fill(.tint)
                    .frame(width: line.width, height: line.height)
                    .frame(width: 0, alignment: .trailing)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.9), value: line.width)
                    .offset(
                        x: line.maxX - geometry.frame(in: .global).minX,
                        y: line.minY - geometry.frame(in: .global).minY)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private func tabImage(_ tab: AvenTab) -> some View {
        let essential = drag.essentialWidth != nil
        return HStack(spacing: 9) {
            TabFavicon(tab: tab, store: store, size: essential ? 24 : 16)
            if !essential {
                if tab.isAwayFromPinnedURL {
                    Text("/").font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                }
                Text(tab.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1).transition(.opacity)
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Rectangle().fill(.regularMaterial).overlay(.primary.opacity(0.12))
            }
    }

}

struct InlineTitle: View {
    let value: String
    let font: Font
    @Binding var editing: Bool
    let save: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool
    var body: some View {
        Group {
            if editing {
                TextField("", text: $draft).textFieldStyle(.plain).focused($focused)
                    .accessibilityLabel("Rename \(value)")
                    .onAppear {
                        draft = value; DispatchQueue.main.async { focused = true }
                    }
                    .onSubmit(commit)
                    .onExitCommand { editing = false }
                    .onChange(of: focused) { if !focused { commit() } }
                    .onDisappear(perform: commit)
            } else {
                Text(value).lineLimit(1)
            }
        }.font(font)
    }
    private func commit() {
        guard editing else { return }
        editing = false
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { save(name) }
    }
}
