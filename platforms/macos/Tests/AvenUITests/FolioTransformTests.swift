#if AVEN_FOLIO
    import AppKit
    import CAvenFolio
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioTransformTests: XCTestCase {
        private func fixture() throws -> FolioMetalView {
            let s = try XCTUnwrap(FolioSession())
            let view = FolioMetalView(session: s, activate: {})
            view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            s.send(FolioRectangle, at: CGPoint(x: 100, y: 100))
            s.send(FolioMove, at: CGPoint(x: 300, y: 200))
            s.send(FolioCommit)
            s.send(FolioText, text: "Review")
            return view
        }

        private func mouse(
            _ canvas: FolioMetalView, _ type: NSEvent.EventType, _ x: Double, _ y: Double,
            _ flags: NSEvent.ModifierFlags = []
        ) throws {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: flags,
                    timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }

        func testPencilHoldPreviewReleaseAndResume() async throws {
            var views: [FolioMetalView] = []
            defer { for view in views { view.detach() } }
            func stroke(_ points: [CGPoint]) throws -> FolioMetalView {
                let session = try XCTUnwrap(FolioSession())
                let view = FolioMetalView(session: session, activate: {})
                views.append(view)
                view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
                session.perform(.pen)
                for (i, p) in points.enumerated() {
                    try mouse(view, i == 0 ? .leftMouseDown : .leftMouseDragged, p.x, p.y)
                }
                return view
            }
            let points = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 104), CGPoint(x: 300, y: 100)]
            let line = try stroke(points)
            let before = line.session.drawing
            var saves = 0
            line.session.save = { _ in saves += 1 }
            let square = try stroke([
                .init(x: 100, y: 100), .init(x: 300, y: 100), .init(x: 300, y: 300),
                .init(x: 100, y: 300), .init(x: 100, y: 100),
            ])
            let ovals = try [100.0, 60.0].map { height in
                try stroke(
                    (0...48).map { i in
                        let angle = Double(i) * .pi / 24
                        return CGPoint(x: 200 + 100 * cos(angle), y: 200 + height * sin(angle))
                    })
            }
            let resumed = try stroke(points)
            let interrupted = try stroke(points)
            let cancelled = try stroke(points)
            XCTAssertTrue(cancelled.cancelGesture())
            let quick = try stroke(points)
            try mouse(quick, .leftMouseUp, 300, 100)
            try await Task.sleep(for: .milliseconds(850))
            XCTAssertTrue(line.session.send(FolioMorph, scale: 0))
            XCTAssertFalse(quick.session.send(FolioMorph, scale: 0))
            XCTAssertFalse(cancelled.session.send(FolioMorph, scale: 0))
            interrupted.advancePencilMorph(to: 0.5)
            XCTAssertTrue(interrupted.cancelGesture())
            XCTAssertEqual(interrupted.session.drawing, before)
            XCTAssertFalse(interrupted.session.send(FolioMorph, scale: 1))
            line.advancePencilMorph(to: 0.5)
            resumed.advancePencilMorph(to: 0.25)
            square.advancePencilMorph(to: 1)
            XCTAssertEqual(line.session.drawing, before)
            XCTAssertEqual(saves, 0)
            XCTAssertEqual(cancelled.session.drawing, before)
            XCTAssertEqual(quick.session.tool, .pen)
            try mouse(resumed, .leftMouseDragged, 350, 240)
            XCTAssertFalse(resumed.session.send(FolioMorph, scale: 0.75))
            try mouse(resumed, .leftMouseUp, 350, 240)
            XCTAssertEqual(resumed.session.tool, .pen)
            let uninterrupted = try stroke(points + [CGPoint(x: 350, y: 240)])
            try mouse(uninterrupted, .leftMouseUp, 350, 240)
            XCTAssertEqual(resumed.session.drawing, uninterrupted.session.drawing)

            try mouse(line, .leftMouseUp, 301, 101)
            let s = line.session
            XCTAssertEqual(saves, 1)
            XCTAssertFalse(s.send(FolioMorph, scale: 1))
            XCTAssertEqual(s.tool, .select)
            XCTAssertEqual(s.styleTarget?.kind, .pen)
            XCTAssertEqual(aven_folio_handle(s.handle, 300, 100), 13)
            try mouse(line, .leftMouseDown, 300, 100)
            try mouse(line, .leftMouseUp, 300, 297, .shift)
            XCTAssertEqual(try XCTUnwrap(s.status.angle), .pi / 4, accuracy: 0.00001)
            s.send(FolioUndo)
            s.send(FolioUndo)
            XCTAssertEqual(s.drawing, before)
            try mouse(square, .leftMouseUp, 100, 100)
            XCTAssertEqual(square.session.styleTarget?.kind, .rectangle)
            XCTAssertEqual(aven_folio_handle(square.session.handle, 300, 300), 2)
            for view in ovals {
                try mouse(view, .leftMouseUp, 300, 200)
                XCTAssertEqual(view.session.styleTarget?.kind, .ellipse)
                XCTAssertEqual(aven_folio_handle(view.session.handle, 300, 200), 1)
            }
            for view in [square] + ovals {
                XCTAssertEqual(view.session.tool, .select)
                XCTAssertEqual(view.session.status.style?.fillOpacity, 0)
                view.session.send(FolioText, text: "Editable")
                XCTAssertEqual(view.session.status.text, "Editable")
                XCTAssertNil(view.session.failure)
            }
        }

        func testOptionDragCopiesOnceAndEscapeRestoresOriginal() throws {
            let canvas = try fixture()
            defer { canvas.detach() }
            let s = canvas.session
            let original = s.drawing
            var saves = 0
            s.save = { _ in saves += 1 }
            try mouse(canvas, .leftMouseDown, 190, 150, .option)
            try mouse(canvas, .leftMouseUp, 191, 151, .option)
            XCTAssertEqual(s.status.count, 1)
            XCTAssertEqual(saves, 0)
            for cancel in [true, false] {
                try mouse(canvas, .leftMouseDown, 190, 150, .option)
                try mouse(canvas, .leftMouseDragged, 280, 180, .option)
                try mouse(canvas, .leftMouseDragged, 490, 250)
                XCTAssertEqual(s.status.count, 2)
                XCTAssertEqual(s.status.selection, 2)
                XCTAssertEqual(s.status.text, "Review")
                XCTAssertEqual(s.drawing, original)
                XCTAssertEqual(saves, 0)
                if cancel {
                    XCTAssertTrue(canvas.cancelGesture())
                    XCTAssertEqual(s.status.count, 1)
                    XCTAssertEqual(s.status.selection, 1)
                } else {
                    try mouse(canvas, .leftMouseUp, 490, 250)
                }
            }
            XCTAssertEqual(saves, 1)
            XCTAssertEqual(aven_folio_handle(s.handle, 400, 200), 2)
            let copied = s.drawing
            s.perform(.undo)
            XCTAssertEqual(s.drawing, original)
            s.perform(.redo)
            XCTAssertEqual(s.drawing, copied)
            try mouse(canvas, .leftMouseDown, 190, 150)
            try mouse(canvas, .leftMouseUp, 190, 150)
            XCTAssertEqual(s.status.selection, 1)
            XCTAssertNil(s.failure)
        }

        func testOptionDragCopiesSelectedGroup() throws {
            let canvas = try fixture()
            defer { canvas.detach() }
            let s = canvas.session
            s.send(FolioEllipse, at: CGPoint(x: 400, y: 100))
            s.send(FolioMove, at: CGPoint(x: 600, y: 200))
            s.send(FolioCommit)
            try mouse(canvas, .leftMouseDown, 50, 50, .option)
            try mouse(canvas, .leftMouseUp, 650, 250, .option)
            XCTAssertEqual(s.status.multiple, 2)
            s.perform(.group)
            let original = s.drawing
            try mouse(canvas, .leftMouseDown, 200, 150, .option)
            try mouse(canvas, .leftMouseUp, 200, 350, .option)
            XCTAssertEqual(s.status.count, 4)
            XCTAssertEqual(s.status.multiple, 2)
            XCTAssertTrue(s.status.grouped)
            XCTAssertEqual(aven_folio_handle(s.handle, 600, 400), 2)
            s.perform(.undo)
            XCTAssertEqual(s.drawing, original)
            XCTAssertNil(s.failure)
        }

        func testMarqueeCommandClickAndGroupLifecycle() throws {
            let canvas = try fixture()
            defer { canvas.detach() }
            let s = canvas.session
            s.send(FolioEllipse, at: CGPoint(x: 400, y: 100))
            s.send(FolioMove, at: CGPoint(x: 600, y: 200))
            s.send(FolioCommit)
            let original = s.drawing
            var saves = 0
            s.save = { _ in saves += 1 }
            func click(_ x: Double, _ y: Double, _ flags: NSEvent.ModifierFlags = []) throws {
                try mouse(canvas, .leftMouseDown, x, y, flags)
                try mouse(canvas, .leftMouseUp, x, y, flags)
            }
            func groupKey(_ flags: NSEvent.ModifierFlags) throws {
                let key = try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags,
                        timestamp: 0, windowNumber: 0, context: nil, characters: "g", charactersIgnoringModifiers: "g",
                        isARepeat: false, keyCode: 5))
                XCTAssertTrue(canvas.handleShortcut(key))
            }
            try mouse(canvas, .leftMouseDown, 245, 40)
            try mouse(canvas, .leftMouseDragged, 455, 155)
            try mouse(canvas, .leftMouseUp, 455, 155)
            XCTAssertEqual(s.status.multiple, 2)
            XCTAssertTrue(s.available(.delete))
            XCTAssertTrue(s.available(.group))
            XCTAssertEqual(s.toolbarState[2], 1)
            try click(200, 150, .command)
            XCTAssertEqual(s.status.selection, 2)
            XCTAssertEqual(s.status.multiple, 0)
            try click(200, 150, .command)
            XCTAssertEqual(s.status.multiple, 2)
            XCTAssertEqual(saves, 0)
            try groupKey(.command)
            XCTAssertTrue(s.status.grouped)
            XCTAssertTrue(s.available(.ungroup))
            XCTAssertEqual(saves, 1)
            let grouped = s.drawing
            try click(60, 400)
            XCTAssertEqual(s.status.multiple, 0)
            try mouse(canvas, .leftMouseDown, 200, 150)
            try mouse(canvas, .leftMouseDragged, 230, 210)
            XCTAssertTrue(canvas.cancelGesture())
            XCTAssertEqual(s.drawing, grouped)
            try mouse(canvas, .leftMouseDown, 200, 150)
            try mouse(canvas, .leftMouseUp, 230, 210)
            XCTAssertEqual(saves, 2)
            XCTAssertEqual(aven_folio_handle(s.handle, 630, 260), 2)
            try mouse(canvas, .leftMouseDown, 630, 260)
            try mouse(canvas, .leftMouseUp, 680, 270, [.option, .shift])
            XCTAssertEqual(aven_folio_handle(s.handle, 80, 150), 2)
            try mouse(canvas, .leftMouseDown, 690, 140, .shift)
            try mouse(canvas, .leftMouseUp, 450, 520, .shift)
            XCTAssertEqual(saves, 4)
            XCTAssertTrue(s.status.grouped)
            let reopened = try XCTUnwrap(FolioSession(s.drawing))
            reopened.send(FolioSelect, at: CGPoint(x: 380, y: 390), scale: 0)
            reopened.send(FolioCommit)
            XCTAssertTrue(reopened.status.grouped)
            try groupKey([.command, .shift])
            XCTAssertFalse(s.status.grouped)
            XCTAssertTrue(canvas.cancelGesture())
            XCTAssertEqual(s.status.multiple, 0)
            try click(380, 390)
            XCTAssertEqual(s.status.selection, 2)
            for _ in 0..<5 { s.perform(.undo) }
            XCTAssertEqual(s.drawing, original)
            XCTAssertNil(s.failure)
        }

        func testDiamondAndThickLineFrameTracksAnimatedZoom() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            s.send(FolioSize, at: CGPoint(x: 800, y: 600))
            s.send(FolioDiamond, at: CGPoint(x: 100, y: 100))
            s.send(FolioMove, at: CGPoint(x: 300, y: 400))
            s.send(FolioCommit)
            XCTAssertTrue(s.send(FolioBeginTransform, at: CGPoint(x: 310, y: 90)))
            s.send(FolioMoveTransform, at: CGPoint(x: 375, y: 166), scale: 1)
            s.send(FolioCommit)
            XCTAssertEqual(try XCTUnwrap(s.status.angle), .pi / 6, accuracy: 0.00001)
            s.send(FolioPen, at: CGPoint(x: 425, y: 460))
            s.send(FolioMove, at: CGPoint(x: 590, y: 160))
            XCTAssertTrue(s.send(FolioRecognize))
            s.send(FolioCommit)
            s.changeStyle(\.width, to: 23, for: try XCTUnwrap(s.styleTarget))
            let saved = s.drawing
            s.send(FolioSelect, at: CGPoint(x: 200, y: 250), scale: 1)
            XCTAssertEqual(s.status.multiple, 2)
            XCTAssertEqual(aven_folio_handle(s.handle, 113.4, 120.1), 2)
            XCTAssertEqual(aven_folio_handle(s.handle, 33.4, 70.1), 0)
            s.navigation.start(FolioSetZoom, scale: 0.25, in: canvas)
            for progress in [0.0, 0.5, 1.0] {
                s.navigation.advance(to: progress)
                let zoom = s.navigation.viewport.zoom
                let x = 400 + (590 - 400) * zoom + 11.5
                let y = 300 + (460 - 300) * zoom + 11.5
                XCTAssertEqual(aven_folio_handle(s.handle, x, y), 2)
            }
            XCTAssertEqual(s.drawing, saved)
            XCTAssertNil(s.failure)
        }

        func testInkUsesRoundEndpointsForResizing() throws {
            for tool in [FolioPen, FolioArrow] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                defer { canvas.detach() }
                canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
                s.send(tool, at: CGPoint(x: 120, y: 100))
                s.send(FolioMove, at: CGPoint(x: 200, y: 180))
                s.send(FolioMove, at: CGPoint(x: 320, y: 100))
                s.send(FolioCommit)
                let before = s.drawing
                XCTAssertEqual(aven_folio_handle(s.handle, 120, 100), 13)
                XCTAssertEqual(aven_folio_handle(s.handle, 120, 180), 0)
                try mouse(canvas, .leftMouseDown, 320, 100)
                try mouse(canvas, .leftMouseDragged, 120, 400, .shift)
                XCTAssertEqual(s.drawing, before)
                try mouse(canvas, .leftMouseUp, 120, 400, .shift)
                XCTAssertEqual(aven_folio_handle(s.handle, 120, 100), 13)
                XCTAssertEqual(aven_folio_handle(s.handle, 120, 400), 13)
                XCTAssertNotEqual(s.drawing, before)
                s.send(FolioUndo)
                XCTAssertEqual(s.drawing, before)
            }
        }

        func testPlayerSideDragReflowsWithoutStretching() throws {
            for url in [
                "https://open.spotify.com/track/0123456789012345678901", "https://youtu.be/abcdefghijk",
                "https://music.apple.com/us/song/1441164589", "https://music.youtube.com/watch?v=abcdefghijk",
            ] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                defer { canvas.detach() }
                canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
                let item = try XCTUnwrap(FolioMedia.link(url))
                s.applyMedia(item)
                let id = try XCTUnwrap(s.status.selection)
                func sync() { canvas.players.sync(in: canvas, load: false) }
                sync()
                let card = try XCTUnwrap(canvas.players.views[id])
                let initial = card.bounds.size
                let right = 400 + CGFloat(item.width) / 2
                try mouse(canvas, .leftMouseDown, right, 300)
                try mouse(canvas, .leftMouseDragged, right + 110, 300)
                sync()
                XCTAssertEqual(card.bounds.width, initial.width + 110, accuracy: 0.001)
                XCTAssertEqual(card.bounds.height, initial.height, accuracy: 0.001)
                try mouse(canvas, .leftMouseUp, right + 110, 300)
                sync()
                XCTAssertTrue(canvas.players.views[id] === card)
                XCTAssertEqual(
                    card.frame.width / card.bounds.width, card.frame.height / card.bounds.height, accuracy: 0.001)
                let resized = card.bounds
                s.send(FolioZoom, at: CGPoint(x: 400, y: 300), scale: 0.4)
                sync()
                XCTAssertEqual(card.bounds.width, resized.width, accuracy: 0.001)
                XCTAssertEqual(card.bounds.height, resized.height, accuracy: 0.001)
                s.send(FolioUndo)
                sync()
                XCTAssertEqual(card.bounds.width, initial.width, accuracy: 0.001)
                XCTAssertEqual(card.bounds.height, initial.height, accuracy: 0.001)
                let tall = CGRect(x: 100, y: 40, width: initial.width / 2, height: initial.height)
                card.position(tall, zoom: 1)
                XCTAssertEqual(card.bounds.height, initial.height * 2, accuracy: 0.001)
                XCTAssertEqual(card.bounds.width, initial.width, accuracy: 0.001)
            }
        }

        func testInlineMediaHandlesAndPlayerRotation() throws {
            let session = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: session, activate: {})
            defer { canvas.detach() }
            canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            let host = NSView(frame: canvas.frame)
            host.addSubview(canvas)
            let item = try XCTUnwrap(FolioMedia.link("https://open.spotify.com/track/0123456789012345678901"))
            session.applyMedia(item)
            let id = try XCTUnwrap(session.status.selection)
            let original = session.drawing
            let players = canvas.players
            func sync() { players.sync(in: canvas, load: false) }
            sync()
            let card = try XCTUnwrap(players.views[id])
            let layout = card.bounds
            let grip = CGPoint(x: 590, y: 300)
            XCTAssertTrue(players.controls.outline.superlayer === canvas.layer)
            XCTAssertTrue(try XCTUnwrap(players.controls.grips.path).contains(grip))
            let target = canvas.convert(CGPoint(x: 588, y: 300), to: host)
            XCTAssertTrue(canvas.hitTest(target, event: nil) === canvas)
            try mouse(canvas, .leftMouseDown, grip.x, grip.y)
            try mouse(canvas, .leftMouseDragged, 685, 300, [.option, .shift])
            sync()
            XCTAssertEqual(card.frame, CGRect(x: 115, y: 162, width: 570, height: 276))
            XCTAssertEqual(card.bounds, layout)
            XCTAssertEqual(session.drawing, original)
            try mouse(canvas, .leftMouseUp, 685, 300, [.option, .shift])
            sync()
            XCTAssertEqual(session.selectedMedia?.width, 570)
            XCTAssertEqual(session.selectedMedia?.height, 276)
            let sized = session.drawing
            try mouse(canvas, .leftMouseDown, 697, 438)
            try mouse(canvas, .leftMouseDragged, 262, 597, .shift)
            sync()
            XCTAssertTrue(card === players.views[id])
            let edge = card.convert(CGPoint(x: layout.maxX, y: layout.midY), to: canvas)
            XCTAssertEqual(edge.x, 400, accuracy: 0.01)
            XCTAssertEqual(edge.y, 585, accuracy: 0.01)
            XCTAssertTrue(try XCTUnwrap(players.controls.grips.path).contains(edge))
            XCTAssertEqual(session.drawing, sized)
            try mouse(canvas, .leftMouseUp, 262, 597, .shift)
            let saved = session.drawing
            let reopened = FolioMetalView(session: try XCTUnwrap(FolioSession(saved)), activate: {})
            defer { reopened.detach() }
            reopened.frame = canvas.frame
            reopened.players.sync(in: reopened, load: false)
            let restored = try XCTUnwrap(reopened.players.views[id])
            XCTAssertEqual(restored.bounds, layout)
            XCTAssertEqual(
                restored.convert(CGPoint(x: layout.maxX, y: layout.midY), to: reopened).y, 585, accuracy: 0.01)
            session.send(FolioUndo)
            XCTAssertEqual(session.drawing, sized)
            session.send(FolioUndo)
            XCTAssertEqual(session.drawing, original)
            sync()
            XCTAssertNil(players.controls.outline.superlayer)
            XCTAssertTrue(card === players.views[id])
        }

        func testConstrainedResizeCancelAndUndo() throws {
            let canvas = try fixture()
            defer { canvas.detach() }
            let s = canvas.session
            let before = s.drawing
            var saves = 0
            s.save = { _ in saves += 1 }
            XCTAssertEqual(aven_folio_handle(s.handle, 300, 150), 1)
            try mouse(canvas, .leftMouseDown, 300, 150, .shift)
            try mouse(canvas, .leftMouseDragged, 350, 165, [.shift, .option])
            XCTAssertEqual(s.drawing, before)
            XCTAssertTrue(canvas.cancelGesture())
            XCTAssertEqual(saves, 0)
            XCTAssertEqual(aven_folio_handle(s.handle, 100, 100), 2)
            try mouse(canvas, .leftMouseDown, 300, 200, [.shift, .option])
            try mouse(canvas, .leftMouseDragged, 350, 225, [.shift, .option])
            try mouse(canvas, .leftMouseUp, 350, 225, [.shift, .option])
            XCTAssertEqual(saves, 1)
            XCTAssertEqual(aven_folio_handle(s.handle, 50, 75), 2)
            XCTAssertEqual(aven_folio_handle(s.handle, 350, 225), 2)
            XCTAssertEqual(s.status.text, "Review")
            let saved = s.drawing
            s.send(FolioUndo)
            XCTAssertEqual(s.drawing, before)
            s.send(FolioRedo)
            XCTAssertEqual(s.drawing, saved)
            XCTAssertNil(s.failure)
        }

        func testRotationCursors() throws {
            let cursors = FolioMetalView.rotationCursors
            XCTAssertEqual(cursors.count, 8)
            let strip = NSImage(size: CGSize(width: 256, height: 32), flipped: true) { _ in
                NSColor.lightGray.setFill()
                NSRect(x: 0, y: 0, width: 256, height: 32).fill()
                for (index, cursor) in cursors.enumerated() {
                    let frame = CGRect(x: index * 32, y: 0, width: 32, height: 32)
                    cursor.image.draw(
                        in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                return true
            }
            let bitmap = try XCTUnwrap(strip.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            if let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("rotation-cursors.png"))
            }
        }

        func testStickyNoteHandlesEditingAndHistory() throws {
            try checkTextFrame(note: true)
        }

        func testPlainTextHandlesEditingAndHistory() throws {
            try checkTextFrame(note: false)
        }

        private func checkTextFrame(note: Bool) throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            s.perform(note ? .note : .text)
            try mouse(canvas, .leftMouseDown, 100, 100)
            try mouse(canvas, .leftMouseUp, 300, 200)
            let editor = try XCTUnwrap(canvas.inlineEditor)
            editor.input.insertText("Review", replacementRange: NSRange(location: 0, length: 0))
            let before = s.drawing
            XCTAssertEqual(aven_folio_handle(s.handle, 300, 150), 1)
            try mouse(canvas, .leftMouseDown, 300, 150, [.shift, .option])
            XCTAssertNil(canvas.inlineEditor)
            try mouse(canvas, .leftMouseDragged, 340, 150, [.shift, .option])
            XCTAssertEqual(s.drawing, before)
            try mouse(canvas, .leftMouseUp, 340, 150, [.shift, .option])
            XCTAssertEqual(aven_folio_handle(s.handle, 60, 80), 2)
            XCTAssertEqual(aven_folio_handle(s.handle, 340, 220), 2)
            XCTAssertEqual(s.status.text, "Review")
            XCTAssertEqual(s.styleTarget?.kind, note ? .note : .text)
            let resized = s.drawing
            try mouse(canvas, .leftMouseDown, 350, 70)
            try mouse(canvas, .leftMouseUp, 280, 300, .shift)
            XCTAssertEqual(try XCTUnwrap(s.status.angle), .pi / 2, accuracy: 0.00001)
            let rotated = s.drawing
            canvas.beginTextEditing()
            let rotatedEditor = try XCTUnwrap(canvas.inlineEditor)
            XCTAssertEqual(rotatedEditor.input.string, "Review")
            XCTAssertEqual(rotatedEditor.container.frameCenterRotation, 90, accuracy: 0.001)
            XCTAssertEqual(rotatedEditor.container.bounds.size.width, 252, accuracy: 0.001)
            canvas.finishTextEditing()
            s.send(FolioUndo)
            XCTAssertEqual(s.drawing, resized)
            s.send(FolioUndo)
            XCTAssertEqual(s.drawing, before)
            let reopened = try XCTUnwrap(FolioSession(rotated))
            XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 200, y: 150)))
            XCTAssertEqual(reopened.status.text, "Review")
            XCTAssertEqual(aven_folio_handle(reopened.handle, 200, 290), 3)
            XCTAssertNil(s.failure)
        }

        func testRotationAndInlineEditor() throws {
            let canvas = try fixture()
            defer { canvas.detach() }
            let s = canvas.session
            let before = s.drawing
            XCTAssertEqual(aven_folio_handle(s.handle, 200, 74), 0)
            XCTAssertEqual(aven_folio_handle(s.handle, 300, 100), 4)
            XCTAssertEqual(aven_folio_handle(s.handle, 310, 90), 12)
            try mouse(canvas, .leftMouseDown, 310, 90, .shift)
            try mouse(canvas, .leftMouseDragged, 325, 154, .shift)
            XCTAssertEqual(s.drawing, before)
            try mouse(canvas, .leftMouseUp, 325, 154, .shift)
            XCTAssertEqual(try XCTUnwrap(s.status.angle), .pi / 6, accuracy: 0.00001)
            canvas.beginTextEditing()
            let editor = try XCTUnwrap(canvas.inlineEditor)
            XCTAssertEqual(editor.input.string, "Review")
            let view = editor.container
            func check(_ x: Double, _ y: Double) {
                let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
                let point = view.convert(c, to: canvas)
                let right = view.convert(CGPoint(x: c.x + 20, y: c.y), to: canvas)
                XCTAssertEqual(point.x, x, accuracy: 0.01)
                XCTAssertEqual(point.y, y, accuracy: 0.01)
                XCTAssertEqual(right.x - point.x, 20 * cos(Double.pi / 6), accuracy: 0.01)
                XCTAssertEqual(right.y - point.y, 10, accuracy: 0.01)
            }
            check(200, 150)
            s.send(FolioPan, at: CGPoint(x: 50, y: 30))
            s.send(FolioZoom, at: CGPoint(x: 250, y: 180), scale: 2)
            canvas.positionEditor()
            check(250, 180)
            canvas.finishTextEditing()
            let reopened = try XCTUnwrap(FolioSession(s.drawing))
            XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 200, y: 150)))
            XCTAssertEqual(reopened.status.angle, s.status.angle)
            XCTAssertNil(s.failure)
        }
    }
#endif
