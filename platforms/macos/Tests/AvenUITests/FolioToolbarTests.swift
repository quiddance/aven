#if AVEN_FOLIO
    import AppKit
    import AvenKit
    import QuartzCore
    import CAvenFolio
    import SwiftUI
    import XCTest
    @testable import AvenUI

    @MainActor
    final class FolioToolbarTests: XCTestCase {
        private func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false)
            throws -> NSEvent
        {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                    characters: text, charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: code))
        }

        func testCanvasShortcutsAndFocus() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            XCTAssertEqual(
                Set(s.shortcuts.bindings.values.flatMap { $0 }).count,
                s.shortcuts.bindings.values.flatMap { $0 }.count)
            for action in FolioAction.allCases {
                let binding = try XCTUnwrap(s.shortcuts.bindings[action]?.first)
                XCTAssertEqual(s.shortcuts.action(for: binding), action)
                let display = action == .delete ? "⌫" : action == .zoomIn ? "⌘+" : binding.display
                XCTAssertTrue(s.toolHelp(action).contains(display))
            }
            s.send(FolioNote)
            s.send(FolioNote)
            let drawing = s.drawing
            for (letter, action) in [
                ("h", FolioAction.hand), ("v", .select), ("t", .text), ("n", .note), ("r", .rectangle),
                ("d", .diamond), ("o", .oval), ("p", .pen), ("a", .arrow), ("c", .connect),
            ] {
                canvas.keyDown(with: try key(letter, 0))
                XCTAssertEqual(s.tool, action)
            }
            XCTAssertEqual(s.primary(.lines), .connect)
            XCTAssertEqual(s.primary(.shapes), .oval)
            canvas.keyDown(with: try key("к", 15))
            XCTAssertEqual(s.tool, .rectangle)
            canvas.keyDown(with: try key("v", 9))
            canvas.keyDown(with: try key("g", 5))
            canvas.keyDown(with: try key("g", 5, repeatKey: true))
            XCTAssertTrue(s.snap)
            XCTAssertFalse(canvas.handleShortcut(try key("t", 17, .command)))
            XCTAssertEqual(s.tool, .select)
            XCTAssertEqual(s.drawing, drawing)
            canvas.keyDown(with: try key("z", 6, .command))
            XCTAssertEqual(s.status.count, 1)
            canvas.keyDown(with: try key("z", 6, [.shift, .command]))
            XCTAssertEqual(s.drawing, drawing)
            canvas.keyDown(with: try key("=", 24, .command))
            XCTAssertEqual(s.navigation.viewport.zoom, 1.25)
            canvas.keyDown(with: try key("0", 29, .command))
            XCTAssertEqual(s.navigation.viewport.zoom, 1)
            canvas.keyDown(with: try key("l", 37))
            guard case .link = s.mediaPanel else { return XCTFail("Expected link sheet") }
            XCTAssertFalse(canvas.handleShortcut(try key("r", 15)))
            s.mediaPanel = nil
            canvas.keyDown(with: try key("i", 34))
            guard case .file = s.mediaPanel else { return XCTFail("Expected file picker") }
            s.mediaPanel = nil
            s.send(FolioNote)
            canvas.beginTextEditing()
            XCTAssertNotNil(canvas.inlineEditor)
            XCTAssertFalse(canvas.handleShortcut(try key("g", 5)))
            XCTAssertFalse(canvas.handleShortcut(try key("z", 6, .command)))
            canvas.finishTextEditing()
            canvas.keyDown(with: try key("\u{7f}", 51))
            XCTAssertEqual(s.drawing, drawing)
            XCTAssertNil(s.failure)
        }

        func testShortcutOverridesUpdateHintsAndDispatch() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            s.send(FolioNote)
            s.shortcuts = FolioShortcuts(
                ShortcutController(
                    platform: .macOS,
                    overrides: [
                        "undo": ShortcutOverride(binding: ShortcutBinding("z", .option)),
                        "redo": ShortcutOverride(binding: nil),
                    ]))
            XCTAssertEqual(s.toolHelp(.undo), "Undo (⌥Z)")
            XCTAssertEqual(s.toolHelp(.redo), "Redo")
            XCTAssertEqual(s.tooltip(.undo).key, "⌥Z")
            XCTAssertNil(s.tooltip(.redo).key)
            XCTAssertFalse(canvas.handleShortcut(try key("z", 6, .command)))
            XCTAssertTrue(canvas.handleShortcut(try key("z", 6, .option)))
            XCTAssertEqual(s.status.count, 0)
            XCTAssertFalse(canvas.handleShortcut(try key("z", 6, [.command, .shift])))
        }

        func testZoomFramesDrawOnMetal() throws {
            let s = try XCTUnwrap(FolioSession())
            let view = FolioMetalView(session: s, activate: {})
            defer { view.detach() }
            s.send(FolioSize, at: CGPoint(x: 960, y: 640))
            s.send(FolioNote)
            s.send(FolioText, text: "Zoom")
            let layer = CAMetalLayer()
            layer.frame = CGRect(x: 0, y: 0, width: 960, height: 640)
            let surface = try XCTUnwrap(aven_folio_attach(1, nil, Unmanaged.passUnretained(layer).toOpaque()))
            defer { aven_folio_detach(surface) }
            XCTAssertTrue(aven_folio_draw(s.handle, surface, 960, 640, 1))
            s.navigation.start(FolioSetZoom, scale: 2, in: view)
            var times = [Double]()
            for frame in 1...12 {
                let previous = s.navigation.viewport.zoom
                let start = CACurrentMediaTime()
                s.navigation.advance(to: Double(frame) / 12)
                XCTAssertTrue(aven_folio_draw(s.handle, surface, 960, 640, 1))
                times.append((CACurrentMediaTime() - start) * 1000)
                XCTAssertGreaterThan(s.navigation.viewport.zoom, previous)
            }
            withExtendedLifetime(layer) {}
            XCTAssertEqual(s.navigation.viewport.zoom, 2)
            print("Folio offscreen zoom frame median ms", times.sorted()[times.count / 2])
        }

        func testNavigationFramesRetargetAndInterrupt() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            s.send(FolioSize, at: CGPoint(x: 720, y: 540))
            s.send(FolioNote)
            let drawing = s.drawing
            s.save = { _ in XCTFail("Navigation unexpectedly edited the document") }
            let state = s.navigation
            state.start(FolioSetZoom, scale: 1.25, in: canvas)
            XCTAssertEqual(state.viewport.zoom, 1)
            state.advance(to: 0.5)
            let half = state.viewport.zoom
            XCTAssertEqual(half, sqrt(1.25), accuracy: 0.0001)
            let next = try XCTUnwrap(state.step(.zoomIn))
            XCTAssertEqual(next, 1.5)
            state.start(FolioSetZoom, scale: next, in: canvas)
            state.advance(to: 0)
            XCTAssertEqual(state.viewport.zoom, half)
            state.advance(to: 1)
            XCTAssertNil(state.targetZoom)
            XCTAssertEqual(state.viewport.zoom, 1.5)
            s.send(FolioPan, at: CGPoint(x: 3000, y: 0))
            state.start(FolioRecenter, scale: 1, in: canvas)
            state.advance(to: 0.5)
            XCTAssertEqual(state.viewport.direction.x, 1500, accuracy: 0.001)
            XCTAssertEqual(state.viewport.zoom, 1.5)
            state.advance(to: 1)
            XCTAssertEqual(state.viewport.direction, .zero)
            state.start(FolioFit, scale: 1, in: canvas)
            state.advance(to: 0.25)
            let interrupted = state.viewport.zoom
            XCTAssertTrue((1.0..<1.5).contains(interrupted))
            s.send(FolioPan, at: CGPoint(x: -50, y: 20))
            state.advance(to: 1)
            XCTAssertEqual(state.viewport.zoom, interrupted)
            state.start(FolioSetZoom, scale: 2, in: canvas)
            XCTAssertTrue(canvas.cancelGesture())
            XCTAssertNil(state.targetZoom)
            XCTAssertEqual(s.drawing, drawing)
            XCTAssertNil(s.failure)
        }

        func testSpaceAndShiftDragTemporarilyOverrideDrawing() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
            func key(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                        characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
            }
            func drag(_ flags: NSEvent.ModifierFlags) throws {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                    let point = CGPoint(x: type == .leftMouseDown ? 100 : 152, y: 125)
                    let event = try XCTUnwrap(
                        NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                    switch type {
                    case .leftMouseDown: canvas.mouseDown(with: event)
                    case .leftMouseDragged: canvas.mouseDragged(with: event)
                    default: canvas.mouseUp(with: event)
                    }
                }
            }
            let data = s.drawing
            s.perform(.rectangle)
            canvas.keyDown(with: try key(.keyDown))
            try drag([])
            canvas.keyUp(with: try key(.keyUp))
            try drag(.shift)
            XCTAssertEqual(s.drawing, data)
            XCTAssertEqual(s.tool, .rectangle)
            try drag([])
            XCTAssertEqual(s.tool, .select)
            XCTAssertEqual(s.status.count, 1)
            XCTAssertNil(s.failure)
        }

        func testTooltipPlacement() {
            let pane = CGSize(width: 320, height: 400)
            let size = CGSize(width: 160, height: 46)
            for x in [10, 142, 274] {
                let button = CGRect(x: x, y: 320, width: 36, height: 36)
                let p = FolioTipLayout.placement(button: button, size: size, pane: pane)
                XCTAssertTrue(p.above)
                XCTAssertEqual(p.arrow.x, button.midX)
                XCTAssertGreaterThanOrEqual(p.body.x, 0)
                XCTAssertLessThanOrEqual(p.body.x + size.width, pane.width)
                XCTAssertEqual(p.body.y + size.height, p.arrow.y)
                XCTAssertLessThan(p.arrow.y, button.minY)
            }
            let zoom = CGRect(x: 270, y: 12, width: 28, height: 28)
            let p = FolioTipLayout.placement(button: zoom, size: size, pane: pane)
            XCTAssertFalse(p.above)
            XCTAssertGreaterThan(p.body.y, zoom.maxY)
            XCTAssertEqual(p.arrow.x, zoom.midX)
        }

        func testGroupedToolPressAndHold() async throws {
            let s = try XCTUnwrap(FolioSession())
            let button = FolioToolButton(frame: NSRect(x: 0, y: 0, width: 36, height: 36))
            button.apply(Data([UInt8(FolioGroup.shapes.rawValue), 0, 1]))
            button.configure(s, activate: {})
            var clicks = 0
            button.fire = { clicks += 1 }
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat = 12, _ flags: NSEvent.ModifierFlags = []) throws
                -> NSEvent
            {
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: x, y: 12), modifierFlags: flags,
                        timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            button.mouseDown(with: try mouse(.leftMouseDown))
            button.mouseUp(with: try mouse(.leftMouseUp))
            XCTAssertEqual(clicks, 1)
            button.mouseDown(with: try mouse(.leftMouseDown))
            button.mouseDragged(with: try mouse(.leftMouseDragged, 70))
            button.mouseUp(with: try mouse(.leftMouseUp))
            button.rightMouseDown(with: try mouse(.rightMouseDown))
            button.mouseDown(with: try mouse(.leftMouseDown, 12, .control))
            button.mouseUp(with: try mouse(.leftMouseUp))
            button.mouseDown(with: try mouse(.leftMouseDown))
            try await Task.sleep(for: .milliseconds(550))
            button.mouseUp(with: try mouse(.leftMouseUp))
            XCTAssertEqual(clicks, 1)
            XCTAssertEqual(button.choice, .rectangle)
            s.perform(.addLink)
            XCTAssertEqual(s.primary(.media), .addLink)
            s.send(FolioNote)
            s.send(FolioCard)
            s.perform(.connect)
            s.perform(.select)
            XCTAssertEqual(s.primary(.lines), .connect)
            s.perform(.undo)
            XCTAssertEqual(s.primary(.lines), .arrow)
            s.perform(.redo)
            XCTAssertEqual(s.primary(.lines), .connect)
        }

        func testNavigationWithoutEditing() throws {
            let s = try XCTUnwrap(FolioSession())
            let state = s.navigation
            s.send(FolioSize, at: CGPoint(x: 640, y: 480))
            s.send(FolioPan, at: CGPoint(x: -900, y: 0))
            XCTAssertEqual(state.viewport.direction, .zero)
            s.send(FolioNote)
            let drawing = s.drawing
            var saves = 0
            s.save = { _ in saves += 1 }
            s.send(FolioSetZoom, scale: 1.5)
            XCTAssertEqual(state.viewport.zoom, 1.5)
            XCTAssertEqual(state.viewport.direction, .zero)
            s.send(FolioPan, at: CGPoint(x: -1400, y: 900))
            XCTAssertEqual(state.viewport.direction.x, -1400, accuracy: 0.001)
            XCTAssertEqual(state.viewport.direction.y, 900, accuracy: 0.001)
            s.send(FolioRecenter)
            XCTAssertEqual(state.viewport.direction, .zero)
            XCTAssertEqual(state.viewport.zoom, 1.5)
            s.send(FolioZoom, at: CGPoint(x: 320, y: 240), scale: 10)
            XCTAssertEqual(state.viewport.zoom, 4)
            s.send(FolioSetZoom)
            XCTAssertEqual(state.viewport.zoom, 1)
            s.send(FolioPan, at: CGPoint(x: -900, y: 0))
            s.perform(.fit)
            XCTAssertEqual(state.viewport.direction, .zero)
            XCTAssertEqual(s.drawing, drawing)
            XCTAssertEqual(saves, 0)
            s.send(FolioPan, at: CGPoint(x: -900, y: 0))
            s.perform(.undo)
            XCTAssertEqual(s.status.count, 0)
            XCTAssertEqual(state.viewport.direction, .zero)
            s.perform(.redo)
            XCTAssertLessThan(state.viewport.direction.x, 0)
            s.send(FolioPan, at: CGPoint(x: 1800, y: 0))
            XCTAssertGreaterThan(state.viewport.direction.x, 0)
            s.send(FolioSize, at: CGPoint(x: 1800, y: 480))
            XCTAssertEqual(state.viewport.direction, .zero)
            XCTAssertNil(s.failure)
        }

        func testPlacementAndHistory() throws {
            let s = try XCTUnwrap(FolioSession())
            var saves = 0
            s.save = { _ in saves += 1 }
            s.perform(.snap)
            XCTAssertTrue(s.snap)
            let placements: [FolioAction] = [.text, .note, .rectangle, .oval, .diamond, .pen, .arrow]
            XCTAssertEqual(FolioGroup.notes.actions, [.note])
            XCTAssertEqual(FolioGroup.notes.label, "Sticky note")
            for (i, action) in placements.enumerated() {
                s.perform(action)
                let origin = CGPoint(x: 101 + i * 50, y: 137)
                let event = try XCTUnwrap(s.tool.placement)
                XCTAssertTrue(s.send(event, at: origin))
                s.send(FolioMove, at: CGPoint(x: origin.x + 90, y: 250))
                s.send(FolioCancel)
                XCTAssertEqual(saves, i)
                XCTAssertTrue(s.send(event, at: origin))
                s.send(FolioMove, at: CGPoint(x: origin.x + 90, y: 250))
                s.send(FolioCommit)
                XCTAssertEqual(saves, i + 1)
                XCTAssertEqual(s.status.plain, action == .text)
                let data = s.drawing
                let copy = try XCTUnwrap(FolioSession(data))
                XCTAssertEqual(copy.status.count, i + 1)
                XCTAssertEqual(copy.drawing, data)
                XCTAssertFalse(copy.snap)
            }
            s.perform(.undo)
            XCTAssertEqual(s.status.count, placements.count - 1)
            s.perform(.redo)
            XCTAssertEqual(s.status.count, placements.count)
        }

        #if AVEN_FOLIO_EIDOS
            func testTwoPalettesAndMenus() async throws {
                let first = try XCTUnwrap(FolioSession())
                let other = try XCTUnwrap(FolioSession())
                let a = FolioPaletteView(session: first, activate: {})
                let b = FolioPaletteView(session: other, activate: {})
                defer { a.close(); b.close() }
                for (view, w, h) in [(a, 432, 36), (b, 216, 72)] {
                    view.frame = NSRect(x: 0, y: 0, width: w, height: h)
                    view.layoutSubtreeIfNeeded()
                    var frames: [CGRect] = []
                    for group in FolioGroup.allCases {
                        let button = try XCTUnwrap(view.control(group))
                        XCTAssertNil(button.toolTip)
                        let tooltip = try XCTUnwrap(button.accessibilityHelp())
                        let primary = first.primary(group)
                        XCTAssertTrue(tooltip.contains(first.toolHelp(primary)))
                        for item in button.choices().items {
                            let action = try XCTUnwrap(FolioAction(rawValue: item.title))
                            XCTAssertEqual(item.keyEquivalent, first.shortcuts.bindings[action]?.first?.key)
                            XCTAssertEqual(item.keyEquivalentModifierMask, [])
                            XCTAssertEqual(item.toolTip, first.toolHelp(action))
                        }
                        let frame = button.convert(button.bounds, to: view)
                        XCTAssertTrue(view.bounds.contains(frame), "\(group) \(frame) in \(view.bounds)")
                        XCTAssertEqual(frame.width, 36)
                        XCTAssertFalse(frames.contains { $0.intersects(frame) })
                        frames.append(frame)
                    }
                }
                XCTAssertEqual(
                    try XCTUnwrap(a.control(.media)).choices().items.map(\.title), ["Choose File…", "Add Link…"])
                XCTAssertEqual(
                    try XCTUnwrap(a.control(.shapes)).choices().items.map(\.title), ["Rectangle", "Ellipse", "Diamond"])
                XCTAssertFalse(try XCTUnwrap(a.control(.lines)?.choices().items.last).isEnabled)
                let note = try XCTUnwrap(a.control(.notes))
                XCTAssertEqual(note.accessibilityHelp(), "Sticky note (N)")
                XCTAssertFalse(note.accessibilityPerformShowMenu())
                var hint: FolioPaletteHint?
                func waitForHint() async throws {
                    let deadline = ContinuousClock.now + .seconds(2)
                    while hint == nil, ContinuousClock.now < deadline {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
                a.showHint = { hint = $0 }
                let frame = note.convert(note.bounds, to: a)
                a.trackPointer(CGPoint(x: frame.midX, y: frame.midY))
                XCTAssertTrue(note.hover)
                try await waitForHint()
                XCTAssertEqual(hint?.group, .notes)
                XCTAssertEqual(hint?.button.midX, frame.midX)
                XCTAssertEqual(hint?.button.minY, 0)
                XCTAssertEqual(first.tooltip(.notes), FolioTooltip(title: "Sticky note", key: "N"))
                a.trackPointer(CGPoint(x: -10, y: -10))
                XCTAssertNil(hint)
                XCTAssertFalse(note.hover)
                b.showHint = { hint = $0 }
                let redo = try XCTUnwrap(b.control(.redo))
                let lower = redo.convert(redo.bounds, to: b)
                b.trackPointer(CGPoint(x: lower.midX, y: lower.midY))
                try await waitForHint()
                XCTAssertEqual(hint?.group, .redo)
                XCTAssertEqual(hint?.button.minY, 36)
                XCTAssertEqual(hint?.button.midX, lower.midX)
                b.trackPointer(.init(x: -1, y: -1))
                XCTAssertNil(hint)
                note.performClick(nil)
                for _ in 0..<20 where first.tool != .note { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(first.tool, .note)
                XCTAssertEqual(other.tool, .select)
                let undo = try XCTUnwrap(a.control(.undo))
                XCTAssertFalse(undo.isEnabled)
                first.send(FolioNote)
                first.send(FolioCard)
                a.refresh()
                XCTAssertTrue(try XCTUnwrap(a.control(.lines)?.choices().items.last).isEnabled)
                XCTAssertTrue(undo.isEnabled)
                XCTAssertTrue(undo === a.control(.undo))
                XCTAssertFalse(try XCTUnwrap(b.control(.undo)).isEnabled)
                undo.performClick(nil)
                for _ in 0..<20 where first.status.count != 1 { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(first.status.count, 1)
                XCTAssertEqual(other.status.count, 0)
                let menu = try XCTUnwrap(a.control(.shapes)).choices()
                menu.performActionForItem(at: 1)
                XCTAssertEqual(first.tool, .oval)
                XCTAssertEqual(other.tool, .select)
                first.tool = .select
                a.refresh()
                let shapes = try XCTUnwrap(a.control(.shapes))
                XCTAssertEqual(shapes.choice, .oval)
                XCTAssertTrue(shapes.accessibilityHelp()?.contains("Ellipse (O)") == true)
                XCTAssertEqual(shapes.choices().items[1].state, .on)
                XCTAssertEqual(b.control(.shapes)?.choice, .rectangle)
                shapes.performClick(nil)
                for _ in 0..<20 where first.tool != .oval { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(first.tool, .oval)
                try XCTUnwrap(b.control(.grid)).performClick(nil)
                for _ in 0..<20 where !other.snap { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertTrue(other.snap)
                XCTAssertFalse(first.snap)
            }

            // Keep the original seven controls for a like-for-like host measurement.
            private struct OriginalToolbar: View {
                @ObservedObject var session: FolioSession
                var body: some View {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            Button("Add Note") { session.send(FolioNote) }.buttonStyle(.borderedProminent)
                            Button("Add Card") { session.send(FolioCard) }
                            Button(session.tool == .connect ? "Cancel Link" : "Connect") {
                                session.tool = session.tool == .connect ? .select : .connect
                            }
                            .disabled(session.status.selection == nil || session.status.count < 2)
                            Button("Delete") { session.send(FolioDelete) }.disabled(session.status.selection == nil)
                            Divider().frame(height: 18)
                            Button("Undo") { session.send(FolioUndo) }.disabled(!session.status.canUndo)
                            Button("Redo") { session.send(FolioRedo) }.disabled(!session.status.canRedo)
                            Button("Fit All") { session.send(FolioFit) }
                        }.padding(.horizontal, 12).frame(height: 42)
                    }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
                }
            }

            func testCompareMountedToolbars() throws {
                for mode in ["eidos", "original", "swiftui"] {
                    var mounts: [Double] = []
                    var updates: [Double] = []
                    for trial in 0...10 {
                        try autoreleasepool {
                            let session = try XCTUnwrap(FolioSession())
                            session.send(FolioNote)
                            session.send(FolioCard)
                            let start = CACurrentMediaTime()
                            let host = NSHostingView(
                                rootView: Group {
                                    if mode == "original" {
                                        OriginalToolbar(session: session)
                                    } else {
                                        FolioToolbar(session: session, activate: {}, useEidos: mode == "eidos")
                                    }
                                }
                                .padding(7).background(.background, in: RoundedRectangle(cornerRadius: 17))
                                .frame(width: 480, height: 76).background(Color.gray.opacity(0.15)))
                            host.frame = NSRect(x: 0, y: 0, width: 480, height: 76)
                            host.layoutSubtreeIfNeeded()
                            if trial > 0 { mounts.append((CACurrentMediaTime() - start) * 1000) }
                            if trial == 0, let directory = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                                host.cacheDisplay(in: host.bounds, to: bitmap)
                                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                                try data.write(
                                    to: URL(fileURLWithPath: directory).appendingPathComponent(
                                        mode + ".png"))
                            }
                            for index in 0..<10 {
                                let update = CACurrentMediaTime()
                                session.tool = index.isMultiple(of: 2) ? .connect : .select
                                host.layoutSubtreeIfNeeded()
                                if trial > 0 { updates.append((CACurrentMediaTime() - update) * 1000) }
                            }
                        }
                    }
                    print(
                        "Folio toolbar mode=\(mode) mount median ms \(mounts.sorted()[5]) update median ms \(updates.sorted()[50])"
                    )
                }
            }
        #endif
    }
#endif
