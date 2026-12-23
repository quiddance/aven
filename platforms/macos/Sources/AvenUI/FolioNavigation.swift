#if AVEN_FOLIO
    import AvenKit
    import CAvenFolio
    import SwiftUI
    import QuartzCore
    #if AVEN_FOLIO_EIDOS
        import EidosHost
    #endif

    @MainActor final class FolioNavigationState: NSObject, ObservableObject {
        struct Viewport: Equatable {
            var zoom: Double = 1
            var direction: CGPoint = .zero
        }

        @Published private(set) var viewport = Viewport()

        #if !AVEN_FOLIO_EIDOS
            private static let levels: [Double] = [0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]
        #endif
        weak var canvas: FolioMetalView?
        @Published private(set) var targetZoom: Double?
        private var display: CADisplayLink?
        private var started: CFTimeInterval = 0
        private var duration: CFTimeInterval = 0

        func step(_ action: FolioAction) -> Double? {
            let zoom = targetZoom ?? viewport.zoom
            #if AVEN_FOLIO_EIDOS
                let next = aven_folio_zoom_step(zoom, action == .zoomIn)
                return next > 0 ? next : nil
            #else
                return action == .zoomIn
                    ? Self.levels.first { $0 > zoom + 0.0001 }
                    : Self.levels.last { $0 < zoom - 0.0001 }
            #endif
        }

        func stop() {
            display?.invalidate()
            display = nil
            if targetZoom != nil { targetZoom = nil }
        }

        func start(_ command: FolioEvent, scale: Double, in view: FolioMetalView) {
            let zoom = aven_folio_start_navigation(view.session.handle, command, scale)
            guard zoom > 0 else { return }
            duration = command == FolioSetZoom ? 0.20 : 0.32
            targetZoom = zoom
            started = CACurrentMediaTime()
            if display == nil, view.window != nil {
                let link = view.displayLink(target: self, selector: #selector(tick(_:)))
                link.add(to: .main, forMode: .common)
                display = link
            }
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let canvas, canvas.window != nil, !canvas.isHiddenOrHasHiddenAncestor else {
                stop()
                return
            }
            advance(to: (link.targetTimestamp - started) / duration)
        }

        func advance(to progress: Double) {
            guard let canvas, targetZoom != nil else { return }
            let t = min(1, max(0, progress))
            let eased = t * t * (3 - 2 * t)
            guard aven_folio_step_navigation(canvas.session.handle, eased) else {
                stop()
                return
            }
            refresh(canvas.session.handle)
            canvas.needsDisplay = true
            if t >= 1 { stop() }
        }

        func refresh(_ handle: OpaquePointer) {
            var values = [0.0, 0.0, 0.0]
            guard aven_folio_navigation(handle, &values) else { return }
            let next = Viewport(zoom: values[0], direction: CGPoint(x: values[1], y: values[2]))
            if next != viewport { viewport = next }
        }
    }

    extension FolioSession {
        func navigate(_ command: FolioEvent, scale: Double = 1) {
            guard let canvas = navigation.canvas, canvas.window != nil, !canvas.isHiddenOrHasHiddenAncestor,
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            else {
                send(command, scale: scale)
                navigation.canvas?.needsDisplay = true
                return
            }
            navigation.start(command, scale: scale, in: canvas)
        }
    }

    struct FolioNavigation: View {
        let session: FolioSession
        @ObservedObject var state: FolioNavigationState
        let toolsHeight: CGFloat
        let activate: () -> Void

        #if AVEN_FOLIO_EIDOS
            @State private var hint: NavigationHint?

            private var snapshot: Data {
                let frame = state.viewport
                return [
                    frame.zoom, state.targetZoom ?? frame.zoom, Double(frame.direction.x), Double(frame.direction.y),
                ]
                .withUnsafeBytes { Data($0) }
            }

            private func navigate(_ intent: Data) {
                guard let action = intent.first else { return }
                if action == 5, intent.count == 3 {
                    activate()
                    session.focusCanvas?()
                    session.navigate(FolioSetZoom, scale: Double(intent.word(at: 1)) / 100)
                } else if action < 5, intent.count == 1 {
                    let actions: [FolioAction] = [.zoomOut, .zoomIn, .recenter, .fit, .actualSize]
                    activate()
                    session.perform(actions[Int(action)])
                }
            }

            private func configure(_ registry: EidosNativeRegistry) {
                registry.register("dev.aven.folio.navigation", version: 1) { label, initial, emit, _ in
                    if initial.first == 3 {
                        let divider = NSBox()
                        divider.boxType = .separator
                        return EidosNativeComponent(
                            view: divider, update: { _ in }, measure: { _ in .zero }, dispose: {})
                    }
                    let button = NavigationButton(frame: .zero)
                    button.session = session
                    button.emit = emit
                    button.showHint = { hint = $0 }
                    button.setAccessibilityLabel(label)
                    button.apply(initial)
                    return EidosNativeComponent(
                        view: button, update: { button.apply($0) }, measure: { _ in .zero },
                        dispose: { button.dispose() })
                }
            }

            private var controls: some View {
                EidosFolioSurface(
                    create: { aven_folio_navigation_create() }, snapshot: snapshot,
                    onIntent: navigate, configure: configure
                )
                .frame(width: 149, height: 28)
                .folioTooltipTarget(hint?.tip, button: hint?.button)
                .onChange(of: scenePhase) { _, phase in if phase != .active { hint = nil } }
                .onDisappear { hint = nil }
                .modifier(FolioControlPlate())
                .accessibilityElement(children: .contain).accessibilityLabel("Canvas navigation")
            }

            @Environment(\.scenePhase) private var scenePhase
        #else
            private var zoom: Double { state.viewport.zoom }
            private var percent: String { "\(Int((zoom * 100).rounded()))%" }

            private func perform(_ action: FolioAction) {
                activate()
                session.perform(action)
            }

            private func icon(_ name: String, size: CGFloat, bold: Bool = false) -> some View {
                AvenIconShape(commands: AvenIconCatalog.commands(for: name, bold: bold) ?? [])
                    .fill(.primary)
                    .frame(width: size, height: size)
            }

            private func step(_ action: FolioAction) -> some View {
                let enabled = state.step(action) != nil
                return Button {
                    perform(action)
                } label: {
                    icon(action.symbol, size: 16, bold: true)
                }.disabled(!enabled).opacity(enabled ? 1 : 0.4)
                    .accessibilityLabel(action.rawValue).folioTooltip(
                        action.rawValue, key: session.shortcuts.keyLabel(action)
                    ).accessibilityHint(session.toolHelp(action))
            }

            private var controls: some View {
                HStack(spacing: 1) {
                    step(.zoomOut)
                    Menu {
                        Button(session.toolHelp(.fit)) { perform(.fit) }
                        Button(session.shortcuts.label(.actualSize, title: "Actual size · 100%")) {
                            perform(.actualSize)
                        }
                        Divider()
                        ForEach([25, 50, 75, 125, 150, 200, 400], id: \.self) { level in
                            Button("\(level)%") {
                                activate()
                                session.focusCanvas?()
                                session.navigate(FolioSetZoom, scale: Double(level) / 100)
                            }
                        }
                    } label: {
                        Text(percent).monospacedDigit().font(.system(size: 12, weight: .semibold))
                            .frame(width: 38, height: 28)
                    }.menuStyle(.borderlessButton).fixedSize()
                        .tint(.primary).accessibilityLabel("Zoom").accessibilityValue(percent)
                        .folioTooltip(
                            "Zoom presets", detail: session.toolHelp(.actualSize) + " · " + session.toolHelp(.fit)
                        )
                        .accessibilityHint(session.toolHelp(.actualSize) + " · " + session.toolHelp(.fit))
                    step(.zoomIn)
                    Divider().frame(height: 16).padding(.horizontal, 4)
                    Button {
                        perform(.recenter)
                    } label: {
                        icon("scope", size: 18, bold: true)
                    }.folioTooltip("Recenter", key: session.shortcuts.keyLabel(.recenter)).accessibilityHint(
                        session.shortcuts.label(.recenter, title: "Recenter without changing zoom")
                    ).accessibilityLabel(
                        "Recenter canvas")
                }.buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .modifier(FolioControlPlate())
                    .accessibilityElement(children: .contain).accessibilityLabel("Canvas navigation")
            }

        #endif

        // Intersect the direction ray with the inset pane, then clear floating controls.
        static func edge(_ direction: CGPoint, in size: CGSize, toolsHeight: CGFloat) -> CGPoint? {
            #if AVEN_FOLIO_EIDOS
                func coordinate(vertical: Bool) -> Double {
                    aven_folio_direction_coordinate(
                        direction.x, direction.y, size.width, size.height, toolsHeight, vertical)
                }
                let x = coordinate(vertical: false)
                let y = coordinate(vertical: true)
                return x.isFinite && y.isFinite ? CGPoint(x: x, y: y) : nil
            #else
                guard direction != .zero, size.width > 64, size.height > 64 else { return nil }
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let ratio = max(abs(direction.x) / (center.x - 32), abs(direction.y) / (center.y - 32))
                let x = center.x + direction.x / ratio
                let y = center.y + direction.y / ratio
                let top: CGFloat = x > size.width - 210 ? 84 : 32
                let bottom = size.height - toolsHeight - 28
                return CGPoint(x: x, y: min(max(y, top), max(32, bottom)))
            #endif
        }

        var body: some View {
            GeometryReader { proxy in
                let direction = state.viewport.direction
                if let point = Self.edge(direction, in: proxy.size, toolsHeight: toolsHeight) {
                    #if AVEN_FOLIO_EIDOS
                        EidosFolioSurface(
                            create: { aven_folio_direction_create() }, snapshot: snapshot,
                            onIntent: navigate, configure: configure
                        )
                        .frame(width: 28, height: 28)
                        .modifier(FolioControlPlate())
                        .folioTooltip("Return to content", key: session.shortcuts.keyLabel(.recenter))
                        .position(point)
                    #else
                        Button {
                            perform(.recenter)
                        } label: {
                            icon("arrow.right", size: 20, bold: true)
                                .rotationEffect(.radians(atan2(direction.y, direction.x)))
                        }.buttonStyle(AvenButtonStyle(layout: .icon(28)))
                            .modifier(FolioControlPlate())
                            .folioTooltip("Return to content", key: session.shortcuts.keyLabel(.recenter))
                            .accessibilityHint(session.shortcuts.label(.recenter, title: "Return to content"))
                            .accessibilityLabel(
                                "Return to content"
                            )
                            .position(point)
                    #endif
                }
            }
            .overlay(alignment: .topTrailing) { controls.padding(14) }
        }
    }

    #if AVEN_FOLIO_EIDOS
        private extension Data {
            func word(at offset: Int) -> UInt16 {
                UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
            }
        }

        private struct NavigationHint {
            let tip: FolioTooltip
            let button: CGRect
        }

        // One native accessibility and focus target per Eidos control. Menu
        // tracking and glyph rendering stay with AppKit.
        private final class NavigationButton: NSButton {
            weak var session: FolioSession?
            var emit: ((Data) -> Void)?
            var showHint: ((NavigationHint?) -> Void)?
            private var tip: FolioTooltip?
            private var presets = [UInt16]()
            private var angle: CGFloat = 0
            private var hover: Task<Void, Never>?

            override init(frame: CGRect) {
                super.init(frame: frame)
                isBordered = false
                title = ""
                imagePosition = .imageOnly
                target = self
                action = #selector(press)
                focusRingType = .exterior
                addTrackingArea(
                    NSTrackingArea(
                        rect: .zero,
                        options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self,
                        userInfo: nil))
            }

            required init?(coder: NSCoder) { nil }

            func apply(_ data: Data) {
                guard let session, data.count >= 3 else { return }
                let size = CGFloat(data[1])
                isEnabled = data[2] != 0
                switch data[0] {
                case 1 where data.count >= 7 && data.count % 2 == 1:
                    let percent = "\(data.word(at: 3))%"
                    presets = stride(from: 5, to: data.count, by: 2).map { data.word(at: $0) }
                    font = .monospacedDigitSystemFont(ofSize: size, weight: .semibold)
                    title = percent
                    image = AvenIcon.image("chevron.down", size: 10, bold: true)
                    imagePosition = .imageTrailing
                    let help = session.toolHelp(.actualSize) + " · " + session.toolHelp(.fit)
                    setAccessibilityValue(percent)
                    setAccessibilityHelp(help)
                    tip = FolioTooltip(title: "Zoom presets", detail: help)
                case 5 where data.count == 11:
                    angle = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 3, as: Double.self) }
                    image = AvenIcon.image("arrow.right", size: size, bold: true)
                    setAccessibilityHelp(session.shortcuts.label(.recenter, title: "Return to content"))
                case 0, 2, 4:
                    let command: FolioAction = data[0] == 4 ? .recenter : data[0] == 2 ? .zoomIn : .zoomOut
                    image = AvenIcon.image(command.symbol, size: size, bold: true)
                    tip = FolioTooltip(
                        title: command == .recenter ? "Recenter" : command.rawValue,
                        key: session.shortcuts.keyLabel(command))
                    setAccessibilityHelp(
                        command == .recenter
                            ? session.shortcuts.label(command, title: "Recenter without changing zoom")
                            : session.toolHelp(command))
                default: return
                }
                needsDisplay = true
            }

            @objc private func press() {
                clearHover()
                if presets.isEmpty { emit?(Data([0])) } else { openMenu() }
            }

            private func openMenu() {
                guard let session else { return }
                let menu = NSMenu()
                let labels =
                    [session.toolHelp(.fit), session.shortcuts.label(.actualSize, title: "Actual size · 100%")]
                    + presets.map { "\($0)%" }
                for (index, label) in labels.enumerated() {
                    if index == 2 { menu.addItem(.separator()) }
                    let item = menu.addItem(withTitle: label, action: #selector(choose(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = index + 1
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 6 : -6), in: self)
            }

            @objc private func choose(_ item: NSMenuItem) { emit?(Data([UInt8(item.tag)])) }

            override func accessibilityPerformShowMenu() -> Bool {
                guard !presets.isEmpty else { return false }
                press()
                return true
            }

            override func keyDown(with event: NSEvent) {
                if event.keyCode == 125 && !presets.isEmpty { press() } else { super.keyDown(with: event) }
            }

            override func mouseEntered(with event: NSEvent) {
                super.mouseEntered(with: event)
                needsDisplay = true
                hover?.cancel()
                hover = Task { [weak self] in
                    do { try await Task.sleep(for: FolioTooltip.delay) } catch { return }
                    guard let self, let tip, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor else { return }
                    showHint?(NavigationHint(tip: tip, button: frame))
                }
            }

            override func mouseExited(with event: NSEvent) {
                super.mouseExited(with: event)
                clearHover()
            }

            private func clearHover() {
                hover?.cancel()
                hover = nil
                needsDisplay = true
                if tip != nil { showHint?(nil) }
            }

            func dispose() {
                emit = nil
                showHint = nil
                hover?.cancel()
            }

            override func draw(_ dirtyRect: NSRect) {
                if isEnabled && (hover != nil || isHighlighted) {
                    NSColor.labelColor.withAlphaComponent(0.15).setFill()
                    NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
                }
                guard angle != 0, let context = NSGraphicsContext.current?.cgContext else {
                    super.draw(dirtyRect)
                    return
                }
                context.saveGState()
                context.translateBy(x: bounds.midX, y: bounds.midY)
                context.rotate(by: isFlipped ? angle : -angle)
                context.translateBy(x: -bounds.midX, y: -bounds.midY)
                super.draw(bounds)
                context.restoreGState()
            }
        }
    #endif
#endif
