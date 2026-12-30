#if AVEN_FOLIO
    import AvenKit
    import CAvenFolio
    import QuartzCore
    import EidosCanvas
    import SwiftUI

    @MainActor
    final class FolioSession: ObservableObject {
        struct TextRun: Decodable, Equatable {
            let end: Int
            let style: FolioStyle
        }

        struct Status: Decodable {
            let textRuns: [TextRun]
            let typing: Bool
            let link: FolioConnection?
            let connecting: Bool
            let media: [String: FolioMedia]
            let mediaOrigin: [Double]?
            let count: Int
            let selection: UInt32?
            let multiple: Int
            let movingObjects: Bool
            let grouped: Bool
            let text: String?
            let plain: Bool
            let style: FolioStyle?
            let kind: FolioKind?
            let editingShape: Bool
            let angle: Double?
            var inspectorKind: FolioKind? { editingShape ? .text : kind }
            let defaults: [String: FolioStyle]
            let notePapers: [FolioNotePaper]
            let canUndo: Bool
            let canRedo: Bool
        }

        private(set) var handle: OpaquePointer
        private(set) var drawing: Data
        @Published private(set) var status: Status
        let navigation = FolioNavigationState()
        private var viewportSize = CGPoint.zero
        @Published var lastTools: [FolioGroup: FolioAction] = [:]
        @Published var tool: FolioAction = .select {
            didSet {
                if tool == .select && lastTools[.pointer] != nil { lastTools.removeValue(forKey: .pointer) }
            }
        }
        private static let defaultShortcuts = FolioShortcuts(ShortcutController(platform: .macOS))
        @Published var shortcuts = FolioSession.defaultShortcuts
        @Published var snap = false
        @Published var smoothConnections = false
        var mediaDirectory: URL?
        weak var browser: AvenStore?
        #if AVEN_FOLIO_SHARING
            let people = FolioParticipants()
            var live: FolioLive?
            func displayedDrawing() -> Data? {
                var count = 0
                guard let bytes = aven_folio_live_page(handle, &count) else { return nil }
                return Data(bytes: bytes, count: count)
            }
            var restoredCamera = false
            func restoreCamera(from previous: FolioSession) {
                guard previous.viewportSize != .zero else { return }
                aven_folio_copy_camera(handle, previous.handle)
                viewportSize = previous.viewportSize
                navigation.refresh(handle)
                restoredCamera = true
            }
        #endif
        var folioTabID: UUID?
        @Published var localPlayerID: UInt32?
        @Published var hiddenPlayers: Set<UInt32> = []
        @Published var mediaPanel: FolioMediaPanel?
        var loadingCard: FolioLoadingCard?
        @Published var importing = false
        var fileImport: Task<Void, Never>?

        private static let editors = NSHashTable<FolioSession>.weakObjects()
        private weak var library: FolioLibrary?
        private var documentID: UUID?
        private var generation: UUID?

        /// Finish composition in every pane before snapshotting or detaching the
        /// document. A media task may still be writing after a pane disappears.
        static func prepareForLibraryAction(_ id: UUID, in library: FolioLibrary) -> Bool {
            let panes = editors.allObjects.filter {
                $0.library === library && $0.documentID == id && $0.generation == library.generation(id)
            }
            guard !panes.contains(where: \.importing) else { return false }
            for session in panes { session.textEditor?.input.canvas?.finishTextEditing() }
            return true
        }

        func bindDrawing(to library: FolioLibrary, entry: FolioLibrary.Entry, onSave: @escaping () -> Void) {
            // Opening a legacy drawing can normalize its bytes before the first edit.
            let id = entry.id
            let generation = library.generation(id)
            self.library = library
            documentID = id
            self.generation = generation
            Self.editors.add(self)
            var expected = entry.drawing
            save = { [weak library] data in
                guard let library, library.generation(id) == generation, library.entry(id)?.drawing == expected else {
                    return
                }
                expected = data
                library.update(id, drawing: data)
                onSave()
            }
        }
        @Published var mediaError: String?
        var focusCanvas: (() -> Void)?
        weak var textEditor: FolioInlineEditor?
        @Published var failure: String?
        var save: ((Data) -> Void)?

        init?(_ data: Data? = nil) {
            let canvas: OpaquePointer?
            if let data {
                guard !data.isEmpty else { return nil }
                canvas = data.withUnsafeBytes { aven_folio_open($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
            } else {
                canvas = aven_folio_open(nil, 0)
            }
            guard let canvas else { return nil }
            guard let drawing = Self.bytes(canvas), let status = Self.readStatus(canvas) else {
                aven_folio_close(canvas)
                return nil
            }
            handle = canvas
            self.drawing = drawing
            self.status = status
        }

        deinit { aven_folio_close(handle) }

        private static func bytes(_ handle: OpaquePointer, status: Bool = false) -> Data? {
            var size = 0
            guard let bytes = aven_folio_bytes(handle, status, &size) else { return nil }
            return Data(bytes: bytes, count: size)
        }

        private static func readStatus(_ handle: OpaquePointer) -> Status? {
            guard let data = bytes(handle, status: true) else { return nil }
            return try? JSONDecoder().decode(Status.self, from: data)
        }

        @discardableResult
        func send(_ event: FolioEvent, at point: CGPoint = .zero, scale: Double = 1, text: String? = nil) -> Bool {
            if event == FolioSize && point == viewportSize { return false }
            if navigation.targetZoom != nil && event != FolioConnectionHover && event != FolioGrid {
                navigation.stop()
            }
            let result: UInt32
            if let text {
                let bytes = Array(text.utf8) + [0]
                result = aven_folio_event(handle, event, point.x, point.y, scale, bytes, bytes.count - 1)
            } else {
                result = aven_folio_event(handle, event, point.x, point.y, scale, nil, 0)
            }
            guard result != 0 else {
                failure = "Couldn’t apply this edit."
                return false
            }
            if event == FolioSize { viewportSize = point }
            if result == 2 || event == FolioPan || event == FolioZoom || event == FolioFit
                || event == FolioSize || event == FolioRecenter || event == FolioSetZoom
            {
                navigation.refresh(handle)
            }
            if result == 2 {
                guard let bytes = Self.bytes(handle) else {
                    failure = "Couldn’t save this edit."
                    return false
                }
                drawing = bytes
                save?(bytes)
            }
            #if AVEN_FOLIO_SHARING
                if result == 2 || event == FolioMove || event == FolioMoveTransform || event == FolioRecognize
                    || event == FolioCancel || event == FolioCommit || event == FolioPreviewSize
                    || event == FolioPreviewStyle || event == FolioConnectionPreview
                {
                    live?.changed()
                }
            #endif
            if event == FolioSelect || event == FolioClearSelection || event == FolioCommit || event == FolioBeginCopy
                || result == 2 || event == FolioFormat || event == FolioBegin || event == FolioCancel
                || event == FolioConnect || event == FolioPreviewSize || event == FolioPreviewStyle
                || event == FolioArmConnection || event == FolioConnectionPreview || event == FolioInline
                || event == FolioTextSelection
            {
                if let value = Self.readStatus(handle) {
                    if tool == .connect && !value.connecting { tool = .select }
                    if result == 2 {
                        if let id = localPlayerID,
                            value.media[String(id)]?.samePlayer(as: status.media[String(id)]) != true
                        {
                            localPlayerID = nil
                        }
                        let retained = hiddenPlayers.filter {
                            value.media[String($0)]?.samePlayer(as: status.media[String($0)]) == true
                        }
                        if retained != hiddenPlayers { hiddenPlayers = retained }
                    }
                    if result == 2, let textEditor, textEditor.id == value.selection,
                        event == FolioFormat || (event == FolioText && !status.typing)
                    {
                        textEditor.registerHistory()
                    }
                    status = value
                }
            }
            return result == 3
        }
    }

    struct FolioCanvas: NSViewRepresentable {
        @ObservedObject var session: FolioSession
        let activate: () -> Void

        func makeNSView(context: Context) -> FolioMetalView {
            FolioMetalView(session: session, activate: activate)
        }

        func updateNSView(_ view: FolioMetalView, context: Context) {
            view.activate = activate
            if session.tool != .select { view.finishTextEditing() }
            view.positionEditor()
            view.needsDisplay = true
        }

        static func dismantleNSView(_ view: FolioMetalView, coordinator: ()) {
            view.detach()
        }
    }

    final class FolioMetalView: NSView {
        let session: FolioSession
        var inlineEditor: FolioInlineEditor?
        private let presentation = CanvasSurface(detach: aven_folio_detach)
        let textures = FolioTextures()
        let drop = FolioDrop()
        let players = FolioInlinePlayers()
        private var last: CGPoint?
        private var playPress: CGPoint?
        private var copyStart: CGPoint?
        private var copying = false
        private var dragging = false {
            didSet {
                #if AVEN_FOLIO_SHARING
                    session.live?.dragging = dragging
                #endif
            }
        }
        private var transforming = false
        private var spaceHeld = false
        private var connectionTracking: NSTrackingArea?
        private var placing: FolioAction?
        private var pencilHold: Task<Void, Never>?
        private var holdOrigin: CGPoint?
        private var pencilConverted = false
        private var pencilDisplay: CADisplayLink?
        private var morphStart: CFTimeInterval = 0
        private var initialFit = true
        var activate: () -> Void

        init(session: FolioSession, activate: @escaping () -> Void) {
            self.session = session
            #if AVEN_FOLIO_SHARING
                initialFit = !session.restoredCamera
            #endif
            self.activate = activate
            super.init(frame: .zero)
            session.navigation.canvas = self
            session.focusCanvas = { [weak self] in
                guard let self else { return }
                finishTextEditing()
                window?.makeFirstResponder(self)
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
            }
            wantsLayer = true
            clipsToBounds = true
            setAccessibilityElement(true)
            setAccessibilityRole(.group)
            registerForDraggedTypes(FolioDrop.types)
            setAccessibilityLabel("Folio canvas")
            setAccessibilityHelp(
                "Drop images or links here from a split page. With nothing selected, paste links, images or text. Drag on blank paper to select objects. Command-click to add or remove. Command-G groups, Shift-Command-G ungroups. "
                    + "Option-drag an object or selection to duplicate it. Escape cancels the drag. "
                    + "Drag a square to resize text, shapes, notes or media. Drag just outside a corner to rotate. Drag a round stroke handle to resize and rotate the path. "
                    + "With Freehand, hold still briefly to turn a stroke into a line, circle, ellipse or square. "
                    + "Drag a line endpoint to adjust it. Shift keeps proportions or snaps rotation to 15 degrees. Option resizes from the center. "
                    + "Hold Space or drag with Shift away from handles to pan. Pinch to zoom at the pointer.")
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func viewDidChangeBackingProperties() { needsDisplay = true }
        override func layout() {
            super.layout()
            needsDisplay = true
        }

        override func viewDidHide() {
            super.viewDidHide()
            cursorPresence()
            session.navigation.stop()
            if placing == .pen || copying || copyStart != nil { cancelOperation(nil) }
            players.clear()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            needsDisplay = true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            drop.observe(self)
            if window == nil {
                cursorPresence()
                if placing == .pen || copying || copyStart != nil { cancelOperation(nil) }
                session.navigation.stop()
                players.clear()
            }
            needsDisplay = true
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let connectionTracking { removeTrackingArea(connectionTracking) }
            let area = NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                owner: self)
            connectionTracking = area
            addTrackingArea(area)
        }

        // A curved, double-ended arrow follows the outside of the hovered corner.
        static let rotationCursors: [NSCursor] = (0..<8).map { direction in
            let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { _ in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.translateBy(x: 16, y: 16)
                context.rotate(by: CGFloat(direction) * .pi / 4)
                let arrow = CGMutablePath()
                arrow.move(to: CGPoint(x: -5, y: -10))
                arrow.addCurve(to: CGPoint(x: -5, y: 10), control1: CGPoint(x: 2, y: -5), control2: CGPoint(x: 2, y: 5))
                for side: CGFloat in [-1, 1] {
                    arrow.move(to: CGPoint(x: -5, y: 5 * side))
                    arrow.addLine(to: CGPoint(x: -5, y: 10 * side))
                    arrow.addLine(to: CGPoint(x: 0, y: 10 * side))
                }
                context.setLineCap(.round)
                context.setLineJoin(.round)
                for width: CGFloat in [4, 2] {
                    context.addPath(arrow)
                    context.setStrokeColor(width == 4 ? NSColor.white.cgColor : NSColor.black.cgColor)
                    context.setLineWidth(width)
                    context.strokePath()
                }
                return true
            }
            return NSCursor(image: icon, hotSpot: CGPoint(x: 16, y: 16))
        }

        private func shapeCursor(at position: CGPoint) -> NSCursor? {
            guard session.tool == .select, !spaceHeld, session.status.selection != nil || session.status.multiple > 1
            else { return nil }
            let handle = aven_folio_handle(session.handle, position.x, position.y)
            if handle == 0 { return nil }
            if handle == 13 { return .crosshair }
            if handle >= 5 { return Self.rotationCursors[Int(handle) - 5] }
            if #available(macOS 15.0, *) {
                let positions: [NSCursor.FrameResizePosition] = [.right, .bottomRight, .bottom, .bottomLeft]
                return .frameResize(position: positions[Int(handle) - 1], directions: .all)
            }
            return handle == 1 ? .resizeLeftRight : handle == 3 ? .resizeUpDown : .crosshair
        }

        private func cursorPresence(_ event: NSEvent? = nil) {
            #if AVEN_FOLIO_SHARING
                guard let live = session.live else { return }
                guard let event, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor,
                    visibleRect.contains(point(event))
                else { live.move(nil); return }
                let position = point(event)
                var world: [Double] = [position.x, position.y]
                guard aven_folio_world(session.handle, &world) else { return }
                live.move(CGPoint(x: world[0], y: world[1]))
            #endif
        }

        override func mouseMoved(with event: NSEvent) {
            defer { cursorPresence(event) }
            if session.tool == .select, window != nil {
                if let handle = shapeCursor(at: point(event)) {
                    handle.set()
                } else if inlineEditor == nil {
                    cursor.set()
                } else {
                    super.mouseMoved(with: event)
                }
                return
            }
            guard session.tool == .connect else { super.mouseMoved(with: event); return }
            session.send(FolioConnectionHover, at: point(event))
            needsDisplay = true
        }

        override func mouseExited(with event: NSEvent) {
            cursorPresence()
            guard session.tool == .connect else { super.mouseExited(with: event); return }
            session.send(FolioConnectionHover, scale: 0)
            needsDisplay = true
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            hitTest(point, event: NSApp?.currentEvent)
        }

        func hitTest(_ point: NSPoint, event: NSEvent?) -> NSView? {
            let hit = super.hitTest(point)
            guard let hit, hit !== self else { return hit }
            // At overview zoom, a resize target may overlap the active text editor.
            if inlineEditor != nil, event?.type == .leftMouseDown,
                shapeCursor(at: convert(point, from: superview)) != nil
            {
                return self
            }
            guard let card = players.owner(of: hit) else { return hit }
            // A player can move beneath the pointer mid-pan, including during momentum.
            switch event?.type {
            case .scrollWheel, .beginGesture, .magnify, .endGesture: return self
            default: break
            }
            if shapeCursor(at: convert(point, from: superview)) != nil { return self }
            if session.status.link != nil && !card.frame.insetBy(dx: 8, dy: 8).contains(convert(point, from: superview))
            {
                return self
            }
            if spaceHeld || session.tool != .select || event?.modifierFlags.contains(.shift) == true
                || event?.modifierFlags.contains(.command) == true || event?.modifierFlags.contains(.option) == true
                || card.isHandle(hit)
            {
                return self
            }
            return hit
        }

        func detach() {
            drop.stop()
            if session.navigation.canvas === self {
                session.navigation.stop()
                session.navigation.canvas = nil
            }
            if placing == .pen || copying || copyStart != nil { cancelOperation(nil) }
            players.clear()
            finishTextEditing()
            textures.clear()
            presentation.close()
        }

        override func draw(_ dirtyRect: NSRect) {
            guard bounds.width > 1, bounds.height > 1, let layer else { return }
            let frame = presentation.prepare(
                in: layer, bounds: bounds, scale: window?.backingScaleFactor ?? 1, attach: aven_folio_attach)
            // Fit above the floating tools. Drawing and input still span the entire view.
            let palette = FolioToolbar.paletteSize(width: bounds.width - 38)
            let usableHeight = max(bounds.height * 0.5, bounds.height - palette.height - 32)
            session.send(FolioSize, at: CGPoint(x: bounds.width, y: usableHeight))
            if initialFit {
                session.send(FolioFit)
                initialFit = false
            }
            positionEditor()
            session.loadingCard?.position(in: self)
            if window != nil && !isHiddenOrHasHiddenAncestor { players.sync(in: self) }
            if let frame { textures.sync(session, surface: frame.renderer, view: self) }
            inlineEditor?.prepare(session)
            guard let frame, aven_folio_draw(session.handle, frame.renderer, frame.width, frame.height, frame.scale)
            else {
                if session.failure == nil {
                    DispatchQueue.main.async { [weak self] in
                        self?.session.failure = "Couldn’t draw this Folio. Reopen it to try again."
                    }
                }
                return
            }
            inlineEditor?.updateCaret(session)
        }

        private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            drop.enter(sender, in: self)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) { drop.highlight(false, in: self) }
        override func draggingEnded(_ sender: NSDraggingInfo) { drop.highlight(false, in: self) }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            drop.accept(sender, in: self)
        }

        override func mouseDown(with event: NSEvent) {
            defer { cursorPresence(event) }
            session.navigation.stop()
            activate()
            finishTextEditing()
            window?.makeFirstResponder(self)
            let position = point(event)
            let additive = session.tool == .select && event.modifierFlags.contains(.command)
            if !additive, let handle = shapeCursor(at: position), session.send(FolioBeginTransform, at: position) {
                last = position
                transforming = true
                dragging = true
                if window != nil { handle.set() }
            } else if spaceHeld || event.modifierFlags.contains(.shift) || session.tool == .hand {
                last = position
                if window != nil { NSCursor.closedHand.set() }
            } else if session.tool == .connect {
                session.send(FolioConnect, at: position)
            } else if let op = session.tool.placement {
                placing = session.tool
                last = position
                dragging = session.send(op, at: position)
            } else {
                last = position
                dragging = session.send(FolioSelect, at: position, scale: additive ? 1 : 0)
                if additive && !dragging {
                    last = nil
                    needsDisplay = true
                    return
                }
                if dragging, session.status.movingObjects, event.modifierFlags.contains(.option) {
                    copyStart = position
                } else if dragging, session.playHit(position) {
                    playPress = position
                }
                let removePoint = event.modifierFlags.contains(.option)
                if session.status.link != nil && (removePoint || event.clickCount == 2) {
                    cancelOperation(nil)
                    session.send(FolioBend, at: position, scale: removePoint ? 2 : 3)
                } else if event.clickCount == 2, copyStart == nil {
                    if session.status.text != nil {
                        cancelOperation(nil)
                        beginTextEditing()
                    } else if session.selectedMedia != nil {
                        cancelOperation(nil)
                        session.openMedia()
                    }
                }
            }
            needsDisplay = true
        }

        private func resetPencilHold() {
            pencilDisplay?.invalidate()
            pencilDisplay = nil
            pencilHold?.cancel()
            pencilHold = nil
            holdOrigin = nil
            pencilConverted = false
        }

        private func drawPencil(to position: CGPoint) {
            // Compare against a fixed point so slow motion still restarts the hold.
            if let origin = holdOrigin, hypot(position.x - origin.x, position.y - origin.y) <= 4 {
                if !pencilConverted { session.send(FolioMove, at: position) }
                return
            }
            resetPencilHold()
            session.send(FolioMove, at: position)
            holdOrigin = position
            pencilHold = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !Task.isCancelled, let self, placing == .pen, dragging, session.send(FolioRecognize) else {
                    return
                }
                pencilConverted = true
                needsDisplay = true
                guard window != nil, !isHiddenOrHasHiddenAncestor,
                    !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                else { return }
                advancePencilMorph(to: 0)
                morphStart = CACurrentMediaTime()
                let link = displayLink(target: self, selector: #selector(tickPencil(_:)))
                pencilDisplay = link
                link.add(to: .main, forMode: .common)
            }
        }

        @objc private func tickPencil(_ link: CADisplayLink) {
            guard link === pencilDisplay else { return }
            advancePencilMorph(to: (link.targetTimestamp - morphStart) / 0.18)
        }

        func advancePencilMorph(to progress: Double) {
            guard pencilConverted else { return }
            let t = min(1, max(0, progress))
            let eased = 1 - (1 - t) * (1 - t) * (1 - t)
            let active = session.send(FolioMorph, scale: eased)
            if t >= 1 || !active {
                pencilDisplay?.invalidate()
                pencilDisplay = nil
            }
            needsDisplay = true
        }

        private func drag(to position: CGPoint, flags: NSEvent.ModifierFlags) {
            if transforming {
                let modifiers = (flags.contains(.shift) ? 1 : 0) | (flags.contains(.option) ? 2 : 0)
                session.send(FolioMoveTransform, at: position, scale: Double(modifiers))
                if window != nil { shapeCursor(at: position)?.set() }
            } else if placing == .pen {
                drawPencil(to: position)
            } else {
                if let start = copyStart {
                    guard hypot(position.x - start.x, position.y - start.y) >= 3 else { return }
                    guard session.send(FolioBeginCopy, at: start) else {
                        cancelOperation(nil)
                        return
                    }
                    copyStart = nil
                    copying = true
                    if window != nil { NSCursor.dragCopy.set() }
                }
                session.send(FolioMove, at: position)
            }
        }

        override func flagsChanged(with event: NSEvent) {
            if transforming, let last {
                drag(to: last, flags: event.modifierFlags)
                needsDisplay = true
            } else {
                super.flagsChanged(with: event)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            defer { cursorPresence(event) }
            guard let previous = last else { return }
            let position = point(event)
            if let start = playPress {
                if hypot(position.x - start.x, position.y - start.y) < 4 { return }
                playPress = nil
            }
            if dragging {
                drag(to: position, flags: event.modifierFlags)
                guard dragging else { return }
            } else {
                session.send(FolioPan, at: CGPoint(x: position.x - previous.x, y: position.y - previous.y))
            }
            last = position
            needsDisplay = true
        }

        override func mouseUp(with event: NSEvent) {
            defer { cursorPresence(event) }
            if let start = playPress, hypot(point(event).x - start.x, point(event).y - start.y) < 4 {
                cancelOperation(nil)
                session.openMedia()
                return
            }
            playPress = nil
            var edit = false
            if dragging {
                if let last, point(event) != last { drag(to: point(event), flags: event.modifierFlags) }
                guard dragging else { return }
                session.send(FolioCommit)
                if let placing {
                    if placing != .pen || pencilConverted { session.tool = .select }
                    edit = placing == .note || placing == .text
                }
            }
            resetPencilHold()
            copyStart = nil
            copying = false
            placing = nil
            updateCursor()
            last = nil
            dragging = false
            transforming = false
            if edit { beginTextEditing() }
            needsDisplay = true
        }

        func cancelGesture() -> Bool {
            if session.navigation.targetZoom != nil {
                session.navigation.stop()
                return true
            }
            if !dragging, last == nil, session.tool == .select, session.status.multiple > 1 {
                session.send(FolioClearSelection)
                needsDisplay = true
                return true
            }
            if !dragging, last == nil, session.tool == .select, let id = session.status.selection,
                players.views[id] != nil
            {
                session.hidePlayer(id)
                return true
            }
            guard dragging || session.tool != .select || last != nil else { return false }
            cancelOperation(nil)
            return true
        }

        override func cancelOperation(_ sender: Any?) {
            resetPencilHold()
            playPress = nil
            copyStart = nil
            copying = false
            session.send(FolioCancel)
            session.tool = .select
            placing = nil
            updateCursor()
            last = nil
            dragging = false
            transforming = false
            needsDisplay = true
        }

        private var cursor: NSCursor {
            if copying { return .dragCopy }
            if spaceHeld || session.tool == .hand { return .openHand }
            return session.tool == .select ? .arrow : .crosshair
        }

        private func updateCursor() {
            window?.invalidateCursorRects(for: self)
            if window != nil { cursor.set() }
        }

        override func resetCursorRects() { addCursorRect(visibleRect, cursor: cursor) }

        override func resignFirstResponder() -> Bool {
            spaceHeld = false
            if last != nil { cancelOperation(nil) }
            return super.resignFirstResponder()
        }

        override func keyUp(with event: NSEvent) {
            if event.keyCode == 49 && spaceHeld { spaceHeld = false; updateCursor() } else { super.keyUp(with: event) }
        }

        var canPasteOnCanvas: Bool {
            let state = session.status
            return last == nil && !dragging && !spaceHeld && inlineEditor == nil && session.mediaPanel == nil
                && !session.importing && state.selection == nil && state.multiple == 0 && state.link == nil
                && !state.connecting && !state.movingObjects
        }

        @objc(paste:) func pasteOnCanvas(_ sender: Any?) {
            guard window?.firstResponder === self, canPasteOnCanvas else { return }
            pasteContent(from: session.browser?.pasteboard ?? .general)
        }

        @objc(undo:) func undoDrawing(_ sender: Any?) {
            if last == nil { session.perform(.undo) }
        }
        @objc(redo:) func redoDrawing(_ sender: Any?) {
            if last == nil { session.perform(.redo) }
        }

        // Bare tool keys belong to the canvas responder only. AppKit also
        // offers modified equivalents to every view in the window.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if window?.firstResponder === self, event.type == .keyDown,
                !event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                handleShortcut(event)
            {
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        func handleShortcut(_ event: NSEvent) -> Bool {
            guard inlineEditor == nil, session.mediaPanel == nil else { return false }
            let layout = ShortcutKeyboard.shared.layout
            var binding = layout.binding(for: event)
            if event.modifierFlags.intersection(ShortcutBinding.modifierMask).isEmpty {
                // Use the active Latin layout for single keys even with a non-Latin input source.
                if let key = binding.key.first, !key.isASCII,
                    let mapped = session.shortcuts.bindings.values.joined().first(where: {
                        $0.modifiers == 0 && layout.keyCode(for: $0.key) == UInt32(event.keyCode)
                    })
                {
                    binding = mapped
                } else if event.modifierFlags.contains(.capsLock) {
                    binding = ShortcutBinding(binding.key, modifiers: 0)
                }
            }
            if binding.modifiers != 0, window?.firstResponder === self,
                let browser = session.browser, browser.shortcuts(for: .paste).contains(binding)
            {
                if !event.isARepeat { pasteOnCanvas(nil) }
                return true
            }
            guard let action = session.shortcuts.action(for: binding) else {
                guard last == nil, !spaceHeld, let target = session.styleTarget,
                    target.kind == .text || target.kind == .note,
                    let option = FolioEmphasis.allCases.first(where: { $0.shortcut == binding })
                else { return false }
                if !event.isARepeat { session.toggleEmphasis(option, for: target) }
                return true
            }
            if (action == .group || action == .ungroup) && !session.available(action) { return false }
            guard last == nil, !spaceHeld, session.available(action) else { return true }
            if event.isARepeat, action != .zoomIn && action != .zoomOut { return true }
            session.perform(action)
            needsDisplay = true
            return true
        }

        override func keyDown(with event: NSEvent) {
            if handleShortcut(event) { return }
            switch event.keyCode {
            case 49 where event.modifierFlags.intersection([.command, .control, .option]).isEmpty:
                spaceHeld = true
                updateCursor()
            case 53: if !cancelGesture() { cancelOperation(nil) }
            case _ where dragging: return
            case 36 where session.selectedMedia != nil:
                session.openMedia()
            case 36 where session.status.text != nil:
                session.tool = .select
                beginTextEditing()
            case 123: session.send(FolioPan, at: CGPoint(x: 36, y: 0))
            case 124: session.send(FolioPan, at: CGPoint(x: -36, y: 0))
            case 125: session.send(FolioPan, at: CGPoint(x: 0, y: -36))
            case 126: session.send(FolioPan, at: CGPoint(x: 0, y: 36))
            default: super.keyDown(with: event)
            }
            needsDisplay = true
        }

        override func magnify(with event: NSEvent) {
            defer { cursorPresence(event) }
            guard last == nil else { return }
            session.send(FolioZoom, at: point(event), scale: max(0.1, 1 + event.magnification))
            needsDisplay = true
        }

        override func scrollWheel(with event: NSEvent) {
            defer { cursorPresence(event) }
            guard last == nil else { return }
            if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
                session.send(FolioPan, at: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
            } else {
                session.send(FolioZoom, at: point(event), scale: exp(event.scrollingDeltaY * 0.06))
            }
            needsDisplay = true
        }
    }
#endif
