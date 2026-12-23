#if AVEN_FOLIO
    import AvenCore
    import AvenKit
    import CAvenFolio
    import SwiftUI
    #if AVEN_FOLIO_EIDOS
        import EidosBridge
        import EidosHost
    #endif

    typealias FolioAction = AvenCore.FolioAction
    typealias FolioShortcuts = AvenCore.FolioShortcuts

    extension FolioShortcuts {
        func label(_ action: FolioAction, title: String? = nil) -> String {
            let name = title ?? action.rawValue
            guard let shortcut = keyLabel(action) else { return name }
            return "\(name) (\(shortcut))"
        }

        func keyLabel(_ action: FolioAction) -> String? {
            guard let key = bindings[action]?.first else { return nil }
            if action == .delete { return "⌫" }
            if key == ShortcutBinding("+") { return "⌘+" }
            return key.display
        }
    }

    extension FolioAction {
        var placement: FolioEvent? {
            switch self {
            case .note: FolioPlaceNote
            case .text: FolioPlaceText
            case .rectangle: FolioRectangle
            case .oval: FolioEllipse
            case .diamond: FolioDiamond
            case .arrow: FolioArrow
            case .pen: FolioPen
            default: nil
            }
        }

        var symbol: String {
            switch self {
            case .addFile: "photo.on.rectangle"
            case .addLink: "link"
            case .select: "pointer"
            case .hand: "hand.raised"
            case .text: "textformat.size"
            case .note: "sticky"
            case .rectangle: "box"
            case .oval: "circle"
            case .diamond: "diamond"
            case .pen: "pencil"
            case .arrow: "arrow.up.right"
            case .connect: "arrow.triangle.branch"
            case .snap: "dots"
            case .fit: "arrow.up.left.and.arrow.down.right"
            case .undo: "arrow.counterclockwise"
            case .redo: "arrow.clockwise"
            case .delete: "trash"
            case .group, .ungroup: "square.on.square"
            case .zoomIn: "plus"
            case .zoomOut: "minus"
            case .actualSize, .recenter: "scope"
            }
        }

        var hint: String? {
            switch self {
            case .select: nil
            case .hand: "Drag to pan"
            case .connect: nil
            case .pen: "Pause briefly to make a line or shape"
            case .arrow: "Drag to draw an arrow"
            default: "Click to place or drag to set the size"
            }
        }
    }

    // Order is the numeric tool contract shared with the Eidos surface.
    enum FolioGroup: Int, CaseIterable {
        case pointer, text, notes, shapes, draw, lines, grid, fit, undo, redo, delete, media
        static let allCases: [Self] = [
            .pointer, .text, .notes, .media, .shapes, .draw, .lines, .grid, .fit, .undo, .redo, .delete,
        ]
        var actions: [FolioAction] {
            switch self {
            case .pointer: [.select, .hand]
            case .text: [.text]
            case .media: [.addFile, .addLink]
            case .notes: [.note]
            case .shapes: [.rectangle, .oval, .diamond]
            case .draw: [.pen]
            case .lines: [.arrow, .connect]
            case .grid: [.snap]
            case .fit: [.fit]
            case .undo: [.undo]
            case .redo: [.redo]
            case .delete: [.delete]
            }
        }

        var label: String {
            switch self {
            case .pointer: "Select or pan"
            case .media: "Media"
            case .shapes: "Shapes"
            case .lines: "Arrows and connectors"
            default: actions[0].rawValue
            }
        }
    }

    extension FolioSession {
        func tooltip(_ group: FolioGroup) -> FolioTooltip {
            let action = primary(group)
            let detail = group.actions.count > 1 ? "Hold or right-click for more" : action == .pen ? action.hint : nil
            return FolioTooltip(title: action.rawValue, key: shortcuts.keyLabel(action), detail: detail)
        }

        func toolHelp(_ action: FolioAction) -> String {
            let label = shortcuts.label(action)
            if action == .pen, let hint = action.hint { return label + "\n" + hint }
            if action == .connect && !available(action) { return label + "\nAdd at least two objects to connect them" }
            return label
        }

        func available(_ action: FolioAction) -> Bool {
            switch action {
            case .zoomIn, .zoomOut: navigation.step(action) != nil
            case .addFile, .addLink: !importing
            case .connect: status.count > 1
            case .delete: status.selection != nil || status.multiple > 1
            case .group: tool == .select && status.multiple > 1 && !status.grouped
            case .ungroup: tool == .select && status.grouped
            case .undo: status.canUndo
            case .redo: status.canRedo
            default: true
            }
        }

        func primary(_ group: FolioGroup) -> FolioAction {
            if let chosen = lastTools[group], available(chosen) { return chosen }
            return group.actions[0]
        }

        func perform(_ action: FolioAction) {
            guard available(action) else { return }
            if [.fit, .zoomIn, .zoomOut, .actualSize, .recenter].contains(action) {
                focusCanvas?()
                switch action {
                case .fit: navigate(FolioFit)
                case .recenter: navigate(FolioRecenter)
                case .actualSize: navigate(FolioSetZoom)
                default:
                    if let next = navigation.step(action) { navigate(FolioSetZoom, scale: next) }
                }
                return
            }
            if action != .select,
                let group = FolioGroup.allCases.first(where: { $0.actions.count > 1 && $0.actions.contains(action) }),
                lastTools[group] != action
            {
                lastTools[group] = action
            }
            if tool == .connect && ![.snap, .connect].contains(action) { send(FolioCancel) }
            switch action {
            case .connect:
                tool = .connect
                send(FolioArmConnection, scale: smoothConnections ? 1 : 0)
            case .addFile, .addLink:
                tool = .select
                mediaPanel = action == .addFile ? .file : .link
            case .snap:
                snap.toggle()
                send(FolioGrid, scale: snap ? 1 : 0)
            case .undo: send(FolioUndo)
            case .redo: send(FolioRedo)
            case .delete: send(FolioDelete)
            case .group, .ungroup: send(FolioSetGroup, scale: action == .group ? 1 : -1)
            default: tool = action
            }
            focusCanvas?()
        }

        var toolbarState: Data {
            let group = FolioGroup.allCases.first { $0.actions.contains(tool) } ?? .pointer
            return Data([
                UInt8(group.rawValue), snap ? 1 : 0, available(.delete) ? 1 : 0, status.canUndo ? 1 : 0,
                status.canRedo ? 1 : 0,
            ])
        }
    }

    struct FolioToolbar: View {
        @ObservedObject var session: FolioSession
        var activate: () -> Void
        #if AVEN_FOLIO_EIDOS
            @State private var hint: FolioPaletteHint?
        #endif
        static let defaultEidos = ProcessInfo.processInfo.environment["AVEN_FOLIO_TOOLBAR"] != "swiftui"
        var useEidos: Bool = FolioToolbar.defaultEidos

        static func paletteSize(width: CGFloat) -> CGSize {
            let capacity = max(1, Int(min(width, 432) / 36))
            let rows = (12 + capacity - 1) / capacity
            let columns = (12 + rows - 1) / rows
            return CGSize(width: columns * 36, height: ((12 + columns - 1) / columns) * 36)
        }

        var body: some View {
            #if AVEN_FOLIO_EIDOS
                if useEidos {
                    EidosPalette(session: session, activate: activate) { hint = $0 }
                        .folioTooltipTarget(hint.map { session.tooltip($0.group) }, button: hint?.button)
                } else {
                    reference
                }
            #else
                reference
            #endif
        }

        private var reference: some View {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(FolioGroup.allCases, id: \.rawValue) { group in
                        if group.actions.count > 1 {
                            let tip = session.tooltip(group)
                            FolioGroupedTool(session: session, group: group, activate: activate)
                                .frame(width: 36, height: 36)
                                .folioTooltip(tip.title, key: tip.key, detail: tip.detail)
                        } else {
                            button(group.actions[0])
                        }
                    }
                }.padding(.horizontal, 6).frame(height: 36)
            }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
        }

        private func button(_ action: FolioAction) -> some View {
            Button(action.rawValue) {
                activate(); session.perform(action)
            }
            .disabled(!session.available(action)).fixedSize()
            .folioTooltip(
                action.rawValue, key: session.shortcuts.keyLabel(action), detail: action == .pen ? action.hint : nil
            )
            .accessibilityHint(session.toolHelp(action))
            .foregroundStyle(session.tool == action || (action == .snap && session.snap) ? Color.accentColor : .primary)
        }
    }

    #if AVEN_FOLIO_EIDOS
        struct FolioPaletteHint: Equatable {
            let group: FolioGroup
            let button: CGRect
        }

        struct EidosPalette: NSViewRepresentable {
            @ObservedObject var session: FolioSession
            var activate: () -> Void

            var showHint: (FolioPaletteHint?) -> Void
            func makeNSView(context: Context) -> FolioPaletteView {
                FolioPaletteView(session: session, activate: activate)
            }
            func updateNSView(_ view: FolioPaletteView, context: Context) {
                view.activate = activate
                view.showHint = showHint
                view.refresh()
            }
            func sizeThatFits(_ proposal: ProposedViewSize, nsView: FolioPaletteView, context: Context) -> CGSize? {
                FolioToolbar.paletteSize(width: proposal.width ?? 432)
            }
            static func dismantleNSView(_ view: FolioPaletteView, coordinator: ()) { view.close() }
        }

        final class FolioPaletteView: NSView {
            private let host: EidosHost
            private let session: FolioSession
            private var previous: Data?
            private var lastSize = CGSize.zero
            private weak var hovered: FolioToolButton?
            private var monitor: Any?
            private var hintTask: Task<Void, Never>?
            var showHint: ((FolioPaletteHint?) -> Void)?
            var activate: () -> Void

            init(session: FolioSession, activate: @escaping () -> Void) {
                self.session = session
                self.activate = activate
                let registry = EidosNativeRegistry()
                registry.register("dev.aven.folio.tool", version: 1) { _, initial, emit, _ in
                    let control = FolioToolButton(frame: .zero)
                    control.paletteTracksPointer = true
                    control.fire = { emit(Data([1])) }
                    control.apply(initial)
                    return EidosNativeComponent(
                        view: control, update: { control.apply($0) }, measure: { _ in CGSize(width: 36, height: 36) },
                        dispose: { control.fire = nil })
                }
                guard let app = eidos_app_create() else { preconditionFailure("Could not start Folio tools") }
                host = EidosHost(application: app, registry: registry)
                super.init(frame: .zero)
                addSubview(host.root)
                host.onIntent = { [weak self] data in
                    guard let self, data.count == 1, let group = FolioGroup(rawValue: Int(data[0])) else { return }
                    self.press(group)
                }
                host.lifecycle(0)
                refresh()
            }

            required init?(coder: NSCoder) { nil }
            // Eidos may remount or wrap its native controls. Track the final
            // button frames once per palette, including disabled actions.
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                stopTracking()
                guard let window else { return }
                window.acceptsMouseMovedEvents = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(clearHover),
                    name: NSWindow.didResignKeyNotification, object: window)
                monitor = NSEvent.addLocalMonitorForEvents(matching: [
                    .mouseMoved, .mouseExited, .leftMouseDown, .rightMouseDown, .leftMouseDragged,
                ]) { [weak self] event in
                    guard let self else { return event }
                    if event.window === self.window, event.type == .mouseMoved || event.type == .mouseExited,
                        !self.isHiddenOrHasHiddenAncestor
                    {
                        self.trackPointer(self.convert(event.locationInWindow, from: nil))
                    } else {
                        self.clearHover()
                    }
                    return event
                }
            }

            func trackPointer(_ point: CGPoint) {
                let button =
                    bounds.contains(point)
                    ? (hitTest(convert(point, to: superview)) as? FolioToolButton) : nil
                if hovered === button { return }
                clearHover()
                guard let button else { return }
                hovered = button
                button.hover = true
                let deadline = ContinuousClock.now + FolioTooltip.delay
                hintTask = Task { [weak self, weak button] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard !Task.isCancelled, let self, let button, button === hovered,
                        !self.isHiddenOrHasHiddenAncestor
                    else { return }
                    var frame = button.convert(button.bounds, to: self)
                    if !self.isFlipped { frame.origin.y = self.bounds.height - frame.maxY }
                    self.showHint?(FolioPaletteHint(group: button.group, button: frame))
                }
            }

            @objc private func clearHover() {
                guard hintTask != nil || hovered != nil else { return }
                hintTask?.cancel()
                hintTask = nil
                hovered?.hover = false
                hovered = nil
                showHint?(nil)
            }

            private func stopTracking() {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
                clearHover()
            }

            override func viewDidHide() {
                super.viewDidHide()
                clearHover()
            }

            func close() {
                showHint = nil
                stopTracking()
                host.onIntent = nil
                _ = host.close()
            }
            func refresh() {
                let state = session.toolbarState
                if previous != state && host.updateSnapshot(state) { previous = state }
                configureButtons()
            }
            private func configureButtons() {
                for group in FolioGroup.allCases {
                    guard let button = control(group) else { continue }
                    if group.actions.count > 1 {
                        button.configure(session, activate: activate)
                    } else {
                        button.setAccessibilityHelp(session.toolHelp(group.actions[0]))
                    }
                }
            }
            override func layout() {
                super.layout()
                guard bounds.size != lastSize, bounds.width > 0, bounds.height > 0 else { return }
                clearHover()
                lastSize = bounds.size
                host.root.frame = bounds
                host.resize(bounds.size)
                configureButtons()
            }
            func control(_ group: FolioGroup) -> FolioToolButton? {
                func find(_ view: NSView) -> FolioToolButton? {
                    if let b = view as? FolioToolButton, b.group == group { return b }
                    for child in view.subviews { if let b = find(child) { return b } }
                    return nil
                }
                return find(host.root)
            }
            private func press(_ group: FolioGroup) {
                activate()
                session.perform(session.primary(group))
            }
        }
    #endif

    private struct FolioGroupedTool: NSViewRepresentable {
        @ObservedObject var session: FolioSession
        let group: FolioGroup
        let activate: () -> Void

        func makeNSView(context: Context) -> FolioToolButton { FolioToolButton(frame: .zero) }

        func updateNSView(_ button: FolioToolButton, context: Context) {
            let action = session.primary(group)
            button.apply(
                Data([UInt8(group.rawValue), session.tool == action ? 1 : 0, session.available(action) ? 1 : 0]))
            button.configure(session, activate: activate)
            button.fire = {
                activate()
                session.perform(action)
            }
        }
    }

    final class FolioToolButton: NSButton {
        private(set) var group: FolioGroup = .pointer
        private(set) var choice: FolioAction?
        private weak var session: FolioSession?
        private var activate: (() -> Void)?
        private var hold: Task<Void, Never>?
        private var holdDeadline: ContinuousClock.Instant?

        func configure(_ session: FolioSession, activate: @escaping () -> Void) {
            self.session = session
            self.activate = activate
            let action = session.primary(group)
            if choice != action {
                choice = action
                needsDisplay = true
            }
            let hint = "Hold or right-click for more tools"
            setAccessibilityLabel(action.rawValue)
            setAccessibilityHelp(session.toolHelp(action) + ". " + hint + ", or press Down Arrow")
            isEnabled = session.available(action)
        }

        func choices() -> NSMenu {
            guard let session else { return NSMenu() }
            let menu = NSMenu()
            menu.autoenablesItems = false
            for action in group.actions {
                let key = session.shortcuts.bindings[action]?.first
                let item = NSMenuItem(
                    title: action.rawValue, action: #selector(choose(_:)), keyEquivalent: key?.key ?? "")
                item.keyEquivalentModifierMask = key?.flags ?? []
                item.toolTip = session.toolHelp(action)
                item.target = self
                item.representedObject = action.rawValue
                item.image = FolioToolButton.glyph(action.symbol)
                item.state = choice == action ? .on : .off
                item.isEnabled = session.available(action)
                menu.addItem(item)
            }
            return menu
        }
        @objc private func choose(_ item: NSMenuItem) {
            if let name = item.representedObject as? String, let action = FolioAction(rawValue: name) {
                session?.perform(action)
            }
        }

        private func cancelPress() {
            hold?.cancel()
            hold = nil
            holdDeadline = nil
            highlight(false)
        }

        private func showChoices() {
            cancelPress()
            guard isEnabled, session != nil, window != nil else { return }
            activate?()
            let menu = choices()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 8 + menu.size.height), in: self)
        }

        override func mouseDown(with event: NSEvent) {
            guard session != nil else { super.mouseDown(with: event); return }
            guard isEnabled else { return }
            if event.modifierFlags.contains(.control) { showChoices(); return }
            cancelPress()
            highlight(true)
            let deadline = ContinuousClock.now + .milliseconds(400)
            holdDeadline = deadline
            hold = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard !Task.isCancelled else { return }
                self?.showChoices()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            if hold != nil && !bounds.contains(convert(event.locationInWindow, from: nil)) { cancelPress() }
        }

        override func mouseUp(with event: NSEvent) {
            guard session != nil else { super.mouseUp(with: event); return }
            let click = hold != nil && isEnabled && bounds.contains(convert(event.locationInWindow, from: nil))
            if click, let holdDeadline, ContinuousClock.now >= holdDeadline { showChoices(); return }
            cancelPress()
            if click { pressed() }
        }

        override func rightMouseDown(with event: NSEvent) {
            if session != nil { showChoices() } else { super.rightMouseDown(with: event) }
        }

        override func keyDown(with event: NSEvent) {
            if session != nil && event.keyCode == 125 { showChoices() } else { super.keyDown(with: event) }
        }

        override func accessibilityPerformShowMenu() -> Bool {
            guard session != nil, isEnabled else { return false }
            showChoices()
            return true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { cancelPress() }
            super.viewWillMove(toWindow: newWindow)
        }

        private var active = false
        var paletteTracksPointer = false
        var hover = false { didSet { if oldValue != hover { needsDisplay = true } } }
        var fire: (() -> Void)?
        override var isFlipped: Bool { false }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isBordered = false
            title = ""
            target = self
            action = #selector(pressed)
            focusRingType = .exterior
            addTrackingArea(
                NSTrackingArea(
                    rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self,
                    userInfo: nil))
        }
        required init?(coder: NSCoder) { nil }
        @objc private func pressed() { fire?() }
        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            if !paletteTracksPointer { hover = true }
        }
        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            if !paletteTracksPointer { hover = false }
        }
        override func highlight(_ flag: Bool) { super.highlight(flag); needsDisplay = true }
        func apply(_ data: Data) {
            guard data.count == 3, let key = FolioGroup(rawValue: Int(data[0])) else { return }
            group = key
            active = data[1] != 0
            isEnabled = data[2] != 0
            if session == nil {
                setAccessibilityLabel(key.label)
            }
            setAccessibilityValue(active ? "Selected" : "")
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            let selected = active && group != .grid
            let accent = NSColor.controlAccentColor
            let bg: NSColor =
                selected
                ? accent
                : active
                    ? accent.withAlphaComponent(0.16)
                    : isHighlighted || hover && isEnabled ? .labelColor.withAlphaComponent(0.15) : .clear
            (selected && hover ? accent.blended(withFraction: 0.18, of: .white) ?? accent : bg).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 9, yRadius: 9).fill()
            if group == .grid || group == .undo {
                NSColor.separatorColor.setFill()
                NSRect(x: 0, y: 9, width: 1, height: 18).fill()
            }
            let color: NSColor =
                selected ? .white : active ? accent : isEnabled ? .labelColor : .disabledControlTextColor
            let name = (choice ?? group.actions[0]).symbol
            let image = Self.glyph(name)
            let icon = NSRect(x: bounds.midX - 10, y: bounds.midY - 10, width: 20, height: 20)
            let context = NSGraphicsContext.current?.cgContext
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
            image.draw(in: icon)
            color.setFill()
            icon.fill(using: .sourceIn)
            context?.endTransparencyLayer()
            if group.actions.count > 1 {
                color.withAlphaComponent(0.72).setFill()
                let caret = NSBezierPath()
                caret.move(to: NSPoint(x: 25, y: 9)); caret.line(to: NSPoint(x: 27.5, y: 6.5));
                caret.line(to: NSPoint(x: 30, y: 9))
                caret.close(); caret.fill()
            }
        }

        static func glyph(_ name: String) -> NSImage {
            guard ["pointer", "sticky", "box", "diamond", "dots"].contains(name) else {
                return AvenIcon.image(name, size: 20)
            }
            let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
                NSColor.labelColor.set()
                let path = NSBezierPath()
                path.lineWidth = 1.65
                path.lineJoinStyle = .round
                switch name {
                case "dots":
                    for x in [4, 10, 16] {
                        for y in [4, 10, 16] {
                            NSBezierPath(
                                ovalIn: NSRect(x: CGFloat(x) - 1.4, y: CGFloat(y) - 1.4, width: 2.8, height: 2.8)
                            ).fill()
                        }
                    }
                case "box":
                    path.appendRoundedRect(NSRect(x: 2, y: 3, width: 16, height: 14), xRadius: 3, yRadius: 3)
                case "sticky":
                    path.move(to: NSPoint(x: 3, y: 17)); path.line(to: NSPoint(x: 17, y: 17));
                    path.line(to: NSPoint(x: 17, y: 9))
                    path.line(to: NSPoint(x: 11, y: 3)); path.line(to: NSPoint(x: 3, y: 3)); path.close()
                    path.move(to: NSPoint(x: 11, y: 3)); path.line(to: NSPoint(x: 11, y: 9));
                    path.line(to: NSPoint(x: 17, y: 9))
                case "diamond":
                    path.move(to: NSPoint(x: 10, y: 19)); path.line(to: NSPoint(x: 19, y: 10));
                    path.line(to: NSPoint(x: 10, y: 1)); path.line(to: NSPoint(x: 1, y: 10)); path.close()
                default:
                    path.move(to: NSPoint(x: 3, y: 18)); path.line(to: NSPoint(x: 17, y: 11));
                    path.line(to: NSPoint(x: 11, y: 9)); path.line(to: NSPoint(x: 8, y: 2)); path.close();
                    path.fill()
                }
                path.stroke()
                return true
            }
            image.isTemplate = true
            return image
        }
    }
#endif
