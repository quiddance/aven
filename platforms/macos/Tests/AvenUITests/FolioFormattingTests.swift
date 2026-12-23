#if AVEN_FOLIO
    import AppKit
    import SwiftUI
    import CAvenFolio
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioFormattingTests: XCTestCase {
        func testPlaceTypeClickAwayAndDoubleClick() throws {
            for action in [FolioAction.note, .text] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                canvas.frame = NSRect(x: 0, y: 0, width: 960, height: 700)
                func click(_ point: CGPoint, count: Int = 1) throws {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try XCTUnwrap(
                            NSEvent.mouseEvent(
                                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                context: nil, eventNumber: 0, clickCount: count, pressure: 1))
                        if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
                    }
                }
                s.perform(action)
                try click(CGPoint(x: 100, y: 200))
                let input = try XCTUnwrap(canvas.inlineEditor?.input)
                input.insertText("Check", replacementRange: NSRange(location: 0, length: 0))
                try click(CGPoint(x: 580, y: 320))
                XCTAssertNil(canvas.inlineEditor)
                XCTAssertNil(s.status.selection)
                try click(CGPoint(x: 110, y: 200), count: 2)
                XCTAssertEqual(canvas.inlineEditor?.input.string, "Check")
                XCTAssertNil(s.failure)
            }
        }

        func testShapeLabelEditingAndFormatting() throws {
            for action in [FolioAction.rectangle, .oval, .diamond] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                defer { canvas.detach() }
                canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
                let center = CGPoint(x: 200, y: 160)
                func click(_ count: Int) throws {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try XCTUnwrap(
                            NSEvent.mouseEvent(
                                with: type, location: canvas.convert(center, to: nil), modifierFlags: [], timestamp: 0,
                                windowNumber: 0, context: nil, eventNumber: 1, clickCount: count, pressure: 1))
                        if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
                    }
                }
                s.send(try XCTUnwrap(action.placement), at: CGPoint(x: 70, y: 70))
                s.send(FolioMove, at: CGPoint(x: 330, y: 250))
                s.send(FolioCommit)
                let empty = s.drawing
                try click(1)
                let shape = try XCTUnwrap(s.styleTarget)
                let border = try XCTUnwrap(s.status.style?.color)
                XCTAssertEqual(shape.kind.action, action)
                XCTAssertNil(canvas.inlineEditor)
                try click(2)
                let editor = try XCTUnwrap(canvas.inlineEditor)
                let input = editor.input
                XCTAssertEqual(s.drawing, empty)
                XCTAssertEqual(editor.container.frame.midX, center.x, accuracy: 0.01)
                XCTAssertEqual(editor.container.frame.midY, center.y, accuracy: 0.01)
                XCTAssertGreaterThan(input.textContainerOrigin.y, 0)
                let target = try XCTUnwrap(s.styleTarget)
                XCTAssertEqual(target.kind, .text)
                XCTAssertEqual(target.id, shape.id)
                let text = "Plan\nNext"
                input.insertText(text, replacementRange: NSRange(location: 0, length: 0))
                canvas.positionEditor()
                XCTAssertEqual(input.alignment, .center)
                let typed = s.drawing
                let initialFrame = editor.container.frame
                s.previewSize(96, for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.font?.pointSize, 96)
                XCTAssertEqual(editor.container.frame, initialFrame)
                s.previewSize(nil, for: target)
                XCTAssertEqual(s.drawing, typed)
                s.changeStyle(\.size, to: 19, for: target)
                s.changeStyle(\.font, to: .serif, for: target)
                s.changeStyle(\.align, to: .right, for: target)
                let paint = FolioPaint(rgb: 0x912847, opacity: 100)
                let style = try XCTUnwrap(s.style(for: target))
                s.applyStyle(FolioColorChannel.text.applying(paint, to: style), for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.textColor?.folioRGB, paint.rgb)
                XCTAssertEqual(input.font?.familyName, "Georgia")
                XCTAssertEqual(input.alignment, .right)
                input.cancelOperation(nil)
                XCTAssertEqual(s.styleTarget, shape)
                XCTAssertEqual(s.status.style?.color, border)
                XCTAssertEqual(s.status.count, 1)
                let saved = s.drawing
                try click(2)
                XCTAssertEqual(canvas.inlineEditor?.input.string, text)
                canvas.finishTextEditing()
                XCTAssertEqual(s.drawing, saved)
                for _ in 0..<5 { s.send(FolioUndo) }
                XCTAssertEqual(s.drawing, empty)
                let reopened = try XCTUnwrap(FolioSession(saved))
                XCTAssertTrue(reopened.send(FolioBegin, at: center))
                XCTAssertEqual(reopened.status.text, text)
                XCTAssertEqual(reopened.status.style?.textColor, paint.rgb)
                XCTAssertEqual(reopened.status.style?.size, 19)
                XCTAssertEqual(reopened.status.style?.color, border)
                XCTAssertNil(s.failure)
            }
        }

        func testNoteAndShapeVerticalAlignment() throws {
            for action in [FolioAction.rectangle, .oval, .diamond, .note] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                defer { canvas.detach() }
                canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
                s.send(try XCTUnwrap(action.placement), at: CGPoint(x: 60, y: 80))
                s.send(FolioMove, at: CGPoint(x: 420, y: 340))
                s.send(FolioCommit)
                canvas.beginTextEditing()
                let editor = try XCTUnwrap(canvas.inlineEditor)
                let target = try XCTUnwrap(s.styleTarget)
                let input = editor.input
                if action == .note {
                    XCTAssertEqual(s.status.style?.vertical, .top)
                    XCTAssertEqual(input.textContainerOrigin.y, 0, accuracy: 0.01)
                    s.changeStyle(\.vertical, to: .middle, for: target)
                }
                XCTAssertEqual(s.status.style?.vertical, .middle)
                let frame = editor.container.frame
                input.insertText("One\nTwo", replacementRange: NSRange(location: 0, length: 0))
                canvas.positionEditor()
                let middle = input.textContainerOrigin.y
                XCTAssertGreaterThan(middle, 0)
                let range = NSRange(location: 1, length: 3)
                input.setSelectedRange(range)
                s.changeStyle(\.vertical, to: .top, for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.textContainerOrigin.y, 0, accuracy: 0.01)
                let top = s.drawing
                s.changeStyle(\.vertical, to: .bottom, for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.textContainerOrigin.y, 2 * middle, accuracy: 0.01)
                XCTAssertEqual(input.selectedRange(), range)
                XCTAssertEqual(input.visibleRect.minY, 0, accuracy: 0.01)
                XCTAssertEqual(editor.container.frame, frame)
                XCTAssertEqual(s.status.style?.align, action == .note ? .left : .center)
                let bottom = s.drawing
                s.previewSize(24, for: target)
                canvas.positionEditor()
                XCTAssertLessThan(input.textContainerOrigin.y, 2 * middle)
                s.previewSize(nil, for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.textContainerOrigin.y, 2 * middle, accuracy: 0.01)
                canvas.finishTextEditing()
                XCTAssertEqual(s.drawing, bottom)
                s.perform(.undo)
                XCTAssertEqual(s.drawing, top)
                s.perform(.redo)
                XCTAssertEqual(s.drawing, bottom)
                let reopened = try XCTUnwrap(FolioSession(bottom))
                XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 240, y: 210)))
                XCTAssertEqual(reopened.status.style?.vertical, .bottom)
                XCTAssertEqual(reopened.status.text, "One\nTwo")
                XCTAssertNil(s.failure)
            }
        }

        func testStickyNoteAlignmentDefaultsAndSelection() throws {
            let session = try XCTUnwrap(FolioSession())
            session.perform(.note)
            let tool = try XCTUnwrap(session.styleTarget)
            let empty = session.drawing
            session.changeStyle(\.vertical, to: .bottom, for: tool)
            XCTAssertEqual(session.drawing, empty)
            XCTAssertFalse(session.status.canUndo)
            session.send(FolioPlaceNote, at: CGPoint(x: 100, y: 100))
            session.send(FolioCommit)
            session.perform(.select)
            let note = try XCTUnwrap(session.styleTarget)
            XCTAssertEqual(session.style(for: note)?.vertical, .bottom)
            session.changeStyle(\.vertical, to: .middle, for: note)
            XCTAssertEqual(session.style(for: note)?.vertical, .middle)
            let reopened = try XCTUnwrap(FolioSession(session.drawing))
            XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 150, y: 150)))
            XCTAssertEqual(reopened.status.style?.vertical, .middle)
            session.perform(.note)
            XCTAssertEqual(session.style(for: tool)?.vertical, .bottom)
        }

        func testWrappedShapeLabelAndAutomaticContrast() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            s.send(FolioDiamond, at: CGPoint(x: 100, y: 90))
            s.send(FolioCommit)
            let shape = try XCTUnwrap(s.styleTarget)
            canvas.beginTextEditing()
            let editor = try XCTUnwrap(canvas.inlineEditor)
            let initialFrame = editor.container.frame
            let target = try XCTUnwrap(s.styleTarget)
            s.changeStyle(\.font, to: .rounded, for: target)
            let text = "Review the revised project plan"
            editor.input.insertText(text, replacementRange: NSRange(location: 0, length: 0))
            canvas.positionEditor()
            XCTAssertEqual(editor.container.frame, initialFrame)
            let typed = s.drawing
            s.previewSize(96, for: target)
            canvas.positionEditor()
            XCTAssertEqual(editor.container.frame, initialFrame)
            XCTAssertEqual(s.drawing, typed)
            s.changeStyle(\.size, to: 96, for: target)
            canvas.positionEditor()
            XCTAssertEqual(editor.container.frame, initialFrame)
            XCTAssertTrue(editor.container.contentView.clipsToBounds)
            XCTAssertGreaterThan(editor.input.frame.height, initialFrame.height)
            XCTAssertEqual(editor.input.string, text)
            let saved = s.drawing
            let frame = editor.container.frame
            s.send(FolioZoom, at: frame.origin, scale: 1.5)
            canvas.positionEditor()
            XCTAssertEqual(editor.container.frame.height, frame.height * 1.5, accuracy: 0.01)
            XCTAssertEqual(s.drawing, saved)
            canvas.finishTextEditing()
            XCTAssertNil(s.status.style?.textColor)
            s.changeStyle(\.fill, to: 0x161818, for: shape)
            canvas.beginTextEditing()
            XCTAssertEqual(canvas.inlineEditor?.input.textColor?.folioRGB, 0xffffff)
            XCTAssertEqual(canvas.inlineEditor?.input.string, text)
            canvas.finishTextEditing()
            XCTAssertNil(s.failure)
        }

        func testInlineEditingAndFormatting() throws {
            for action in [FolioAction.note, .text] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                canvas.frame = NSRect(x: 0, y: 0, width: 960, height: 700)
                let start = CGPoint(x: 96, y: 120)
                XCTAssertTrue(s.send(try XCTUnwrap(action.placement), at: start))
                s.send(FolioCommit)
                canvas.beginTextEditing()
                let editor = try XCTUnwrap(canvas.inlineEditor)
                XCTAssertTrue(editor.container.superview === canvas)
                XCTAssertEqual(editor.container.frame.origin, CGPoint(x: 110, y: 134))
                let input = editor.input
                XCTAssertFalse(input.drawsBackground)
                let text = "Hello თბილისი\nFolio"
                input.insertText(text, replacementRange: NSRange(location: 0, length: 0))
                XCTAssertEqual(s.status.text, text)
                let target = try XCTUnwrap(s.styleTarget)
                let before = s.drawing
                input.setSelectedRange(NSRange(location: 3, length: 2))
                s.changeStyle(\.font, to: .serif, for: target)
                s.changeStyle(\.size, to: 28, for: target)
                s.changeStyle(\.align, to: .center, for: target)
                s.changeStyle(\.color, to: 0xaa3048, for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.selectedRange(), NSRange(location: 3, length: 2))
                let selected = try XCTUnwrap(input.textStorage?.attributes(at: 3, effectiveRange: nil))
                XCTAssertEqual((selected[.font] as? NSFont)?.familyName, "Georgia")
                XCTAssertEqual((selected[.font] as? NSFont)?.pointSize, 28)
                XCTAssertEqual(input.alignment, .center)
                XCTAssertEqual((selected[.foregroundColor] as? NSColor)?.folioRGB, 0xaa3048)
                XCTAssertEqual(input.font?.familyName, "Helvetica Neue")
                XCTAssertNotEqual(input.textColor?.folioRGB, 0xaa3048)
                let after = s.drawing
                s.send(FolioPan, at: CGPoint(x: 20, y: 5))
                s.send(FolioZoom, at: CGPoint(x: 116, y: 125), scale: 2)
                canvas.positionEditor()
                XCTAssertEqual(editor.container.frame.origin, CGPoint(x: 144, y: 153))
                XCTAssertEqual(
                    (input.textStorage?.attribute(.font, at: 3, effectiveRange: nil) as? NSFont)?.pointSize, 56)
                XCTAssertEqual(s.drawing, after)
                input.cancelOperation(nil)
                XCTAssertNil(canvas.inlineEditor)
                XCTAssertNil(editor.container.superview)
                for _ in 0..<4 { s.send(FolioUndo) }
                XCTAssertEqual(s.drawing, before)
                for _ in 0..<4 { s.send(FolioRedo) }
                XCTAssertEqual(s.drawing, after)
                let reopened = try XCTUnwrap(FolioSession(after))
                XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 116, y: 145)))
                XCTAssertEqual(reopened.status.text, text)
                XCTAssertEqual(reopened.status.style?.font, .sans)
                reopened.send(FolioInline)
                reopened.send(FolioTextSelection, at: CGPoint(x: 3, y: 5))
                XCTAssertEqual(reopened.status.style?.font, .serif)
                XCTAssertEqual(reopened.status.style?.align, .center)
                XCTAssertEqual(reopened.status.style?.color, 0xaa3048)
                XCTAssertNil(s.failure)
            }
        }

        func testInlineUndoRestoresMixedStylesAndReplacedText() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            s.send(FolioPlaceText, at: CGPoint(x: 100, y: 100))
            s.send(FolioCommit)
            canvas.beginTextEditing()
            let input = try XCTUnwrap(canvas.inlineEditor?.input)
            let history = try XCTUnwrap(input.undoManager)
            let target = try XCTUnwrap(s.styleTarget)
            input.insertText("A🦀bc", replacementRange: NSRange(location: 0, length: 0))
            let original = s.drawing
            let range = NSRange(location: 1, length: 2)
            input.setSelectedRange(range)
            s.changeStyle(\.font, to: .charter, for: target)
            let mixed = s.drawing
            XCTAssertEqual(s.status.textRuns.map(\.end), [1, 3, 5])
            input.insertText("two", replacementRange: range)
            XCTAssertEqual(s.status.textRuns.map(\.end), [1, 4, 6])
            let final = s.drawing
            history.undo()
            XCTAssertEqual(input.string, "A🦀bc")
            XCTAssertEqual(input.selectedRange(), range)
            XCTAssertEqual(s.drawing, mixed)
            history.undo()
            XCTAssertEqual(s.drawing, original)
            XCTAssertEqual(input.selectedRange(), range)
            history.redo()
            XCTAssertEqual(s.drawing, mixed)
            history.redo()
            XCTAssertEqual(s.drawing, final)
            XCTAssertEqual(input.string, "Atwobc")
            XCTAssertNil(s.failure)
        }

        func testDeleteOneRepeatedLetterKeepsItsNeighborsStyle() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            s.send(FolioPlaceText, at: CGPoint(x: 100, y: 100))
            s.send(FolioCommit)
            s.send(FolioText, text: "aaa")
            canvas.beginTextEditing()
            let input = try XCTUnwrap(canvas.inlineEditor?.input)
            input.setSelectedRange(NSRange(location: 1, length: 1))
            s.toggleEmphasis(.bold, for: try XCTUnwrap(s.styleTarget))
            let mixed = s.drawing
            input.setSelectedRange(NSRange(location: 2, length: 0))
            input.deleteBackward(nil)
            XCTAssertEqual(s.status.text, "aa")
            XCTAssertTrue(s.status.textRuns.isEmpty)
            XCTAssertEqual(s.status.style?.bold, false)
            input.keyDown(
                with: try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                        windowNumber: 0, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                        isARepeat: false, keyCode: 6)))
            XCTAssertEqual(s.drawing, mixed)
            XCTAssertEqual(input.string, "aaa")
        }

        func testEmphasisDefaultsAndTyping() throws {
            let s = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: s, activate: {})
            defer { canvas.detach() }
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                    context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
            XCTAssertFalse(canvas.handleShortcut(event))
            s.perform(.text)
            XCTAssertTrue(canvas.handleShortcut(event))
            XCTAssertFalse(s.status.canUndo)
            s.send(FolioPlaceText, at: CGPoint(x: 100, y: 100))
            s.send(FolioCommit)
            s.perform(.select)
            XCTAssertEqual(s.status.style?.bold, true)
            canvas.beginTextEditing()
            let target = try XCTUnwrap(s.styleTarget)
            let input = try XCTUnwrap(canvas.inlineEditor?.input)
            for option in [FolioEmphasis.italic, .underline, .strikethrough] {
                s.toggleEmphasis(option, for: target)
            }
            canvas.positionEditor()
            input.insertText("Plan", replacementRange: NSRange(location: 0, length: 0))
            for font in FolioFont.allCases {
                s.changeStyle(\.font, to: font, for: target)
                canvas.positionEditor()
                let attributes = try XCTUnwrap(input.textStorage?.attributes(at: 0, effectiveRange: nil))
                let face = try XCTUnwrap(attributes[.font] as? NSFont)
                XCTAssertEqual(face.familyName, font.family)
                XCTAssertTrue(NSFontManager.shared.traits(of: face).contains([.boldFontMask, .italicFontMask]))
                XCTAssertEqual(attributes[.underlineStyle] as? Int, 1)
                XCTAssertEqual(attributes[.strikethroughStyle] as? Int, 1)
            }
            canvas.finishTextEditing()
            XCTAssertTrue(canvas.handleShortcut(event))
            XCTAssertEqual(s.status.style?.bold, false)
            XCTAssertEqual(s.status.style?.italic, true)
        }

        func testEmphasisInTextNotesAndShapeLabels() throws {
            let keys: [(String, UInt16, NSEvent.ModifierFlags)] = [
                ("b", 11, .command), ("i", 34, .command), ("u", 32, .command), ("x", 7, [.shift, .command]),
            ]
            for action in [FolioAction.text, .note, .rectangle, .oval, .diamond] {
                let s = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: s, activate: {})
                defer { canvas.detach() }
                canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
                s.send(try XCTUnwrap(action.placement), at: CGPoint(x: 100, y: 100))
                s.send(FolioMove, at: CGPoint(x: 400, y: 300))
                s.send(FolioCommit)
                canvas.beginTextEditing()
                let input = try XCTUnwrap(canvas.inlineEditor?.input)
                input.insertText("Folio", replacementRange: NSRange(location: 0, length: 0))
                let before = s.drawing
                let range = NSRange(location: 1, length: 2)
                input.setSelectedRange(range)
                for (letter, code, flags) in keys {
                    let key = try XCTUnwrap(
                        NSEvent.keyEvent(
                            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                            context: nil, characters: letter, charactersIgnoringModifiers: letter,
                            isARepeat: false, keyCode: code))
                    input.keyDown(with: key)
                }
                XCTAssertEqual(input.selectedRange(), range)
                XCTAssertEqual(input.string, "Folio")
                let font = try XCTUnwrap(input.textStorage?.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
                let traits = NSFontManager.shared.traits(of: font)
                XCTAssertTrue(traits.contains([.boldFontMask, .italicFontMask]), font.fontName)
                for key in [NSAttributedString.Key.underlineStyle, .strikethroughStyle] {
                    XCTAssertEqual(input.typingAttributes[key] as? Int, 1)
                    XCTAssertEqual(input.textStorage?.attribute(key, at: 1, effectiveRange: nil) as? Int, 1)
                    XCTAssertEqual(input.textStorage?.attribute(key, at: 4, effectiveRange: nil) as? Int, 0)
                }
                canvas.finishTextEditing()
                let after = s.drawing
                for _ in keys { s.send(FolioUndo) }
                XCTAssertEqual(s.drawing, before)
                for _ in keys { s.send(FolioRedo) }
                XCTAssertEqual(s.drawing, after)
                let reopened = try XCTUnwrap(FolioSession(after))
                XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 250, y: 200)))
                XCTAssertEqual(reopened.status.style?.bold, false)
                reopened.send(FolioInline)
                reopened.send(FolioTextSelection, at: CGPoint(x: 1, y: 3))
                let style = try XCTUnwrap(reopened.status.style)
                XCTAssertTrue(style.bold && style.italic && style.underline && style.strikethrough)
                XCTAssertEqual(reopened.status.text, "Folio")
            }
        }

        func testLiveMeasurementsCancelOrCommitOnce() throws {
            let cases: [(FolioAction, WritableKeyPath<FolioStyle, Int>)] = [
                (.pen, \.width), (.pen, \.opacity), (.arrow, \.width), (.arrow, \.opacity),
                (.rectangle, \.width), (.rectangle, \.radius), (.diamond, \.radius), (.oval, \.width),
            ]
            for (action, key) in cases {
                let s = try XCTUnwrap(FolioSession())
                s.perform(action)
                let tool = try XCTUnwrap(s.styleTarget)
                let initial = try XCTUnwrap(s.style(for: tool))
                s.adjustStyle(key, for: tool, change: .preview(23))
                XCTAssertEqual(s.style(for: tool), initial)
                s.adjustStyle(key, for: tool, change: .commit(8))
                XCTAssertFalse(s.status.canUndo)
                s.send(try XCTUnwrap(action.placement), at: CGPoint(x: 50, y: 50))
                s.send(FolioMove, at: CGPoint(x: 350, y: 240))
                s.send(FolioCommit)
                s.perform(.select)
                let target = try XCTUnwrap(s.styleTarget)
                let original = s.drawing
                var saves = 0
                s.save = { _ in saves += 1 }
                for value in [9, 15, 32, 23] {
                    s.adjustStyle(key, for: target, change: .preview(value))
                    XCTAssertEqual(s.status.style?[keyPath: key], value)
                    XCTAssertEqual(s.drawing, original)
                }
                s.adjustStyle(key, for: target, change: .cancel)
                XCTAssertEqual(s.status.style?[keyPath: key], 8)
                XCTAssertEqual(saves, 0)
                s.adjustStyle(key, for: target, change: .preview(23))
                s.adjustStyle(key, for: target, change: .commit(23))
                XCTAssertEqual(saves, 1)
                let final = s.drawing
                XCTAssertNotEqual(final, original)
                s.perform(.undo)
                XCTAssertEqual(s.drawing, original)
                s.perform(.redo)
                XCTAssertEqual(s.drawing, final)
                XCTAssertNil(s.failure)
            }
        }

        func testStyleDefaultsAndSelectionAreIndependent() throws {
            for action in [FolioAction.pen, .arrow, .rectangle, .diamond, .oval] {
                let s = try XCTUnwrap(FolioSession())
                let empty = s.drawing
                s.perform(action)
                let tool = try XCTUnwrap(s.styleTarget)
                XCTAssertNil(tool.id)
                s.changeStyle(\.color, to: 0x12ab32, for: tool)
                s.changeStyle(\.opacity, to: 47, for: tool)
                s.changeStyle(\.width, to: 11, for: tool)
                if action == .rectangle || action == .diamond {
                    s.changeStyle(\.radius, to: 35, for: tool)
                }
                if [.rectangle, .diamond, .oval].contains(action) {
                    s.changeStyle(\.fill, to: 0xaa6633, for: tool)
                    s.changeStyle(\.fillOpacity, to: 62, for: tool)
                }
                XCTAssertEqual(s.drawing, empty)
                XCTAssertFalse(s.status.canUndo)
                let style = try XCTUnwrap(s.style(for: tool))
                XCTAssertEqual(style.width, 11)
                XCTAssertTrue(s.send(try XCTUnwrap(action.placement), at: CGPoint(x: 100, y: 100)))
                s.send(FolioMove, at: CGPoint(x: 250, y: 200))
                s.send(FolioCommit)
                s.perform(.select)
                let selected = try XCTUnwrap(s.styleTarget)
                XCTAssertEqual(s.style(for: selected), style)
                let original = s.drawing
                s.changeStyle(\.color, to: 0x405060, for: selected)
                XCTAssertEqual(s.status.style?.color, 0x405060)
                let formatted = s.drawing
                XCTAssertNotEqual(original, formatted)
                s.perform(.undo)
                XCTAssertEqual(s.drawing, original)
                s.perform(.redo)
                let reopened = try XCTUnwrap(FolioSession(s.drawing))
                XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 175, y: 150)))
                reopened.send(FolioCancel)
                XCTAssertEqual(reopened.status.style?.width, 11)
                XCTAssertEqual(reopened.status.style?.opacity, 47)
                XCTAssertEqual(reopened.status.style?.color, 0x405060)
                XCTAssertEqual(reopened.status.style?.fill, style.fill)
                XCTAssertEqual(reopened.status.style?.fillOpacity, style.fillOpacity)
                XCTAssertEqual(reopened.status.style?.radius, style.radius)
                s.perform(action)
                XCTAssertEqual(s.style(for: tool), style)
                XCTAssertNil(s.failure)
            }
        }

        func testSizeDraftAndPresetPrecedence() {
            var draft = FolioSizeDraft()
            XCTAssertEqual(FolioSizeDraft.presets, [10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 72, 96])
            for input in ["", "9", "0", "97", "-15", "12.5", "16pt", "9999999999999999999999"] {
                draft.custom = input
                XCTAssertNil(draft.preview)
            }
            draft.custom = " 27 "
            XCTAssertEqual(draft.preview, 27)
            draft.hovered = 36
            XCTAssertEqual(draft.preview, 36)
            draft.hovered = nil
            XCTAssertEqual(draft.preview, 27)
            draft.step(1, from: 16)
            XCTAssertEqual(draft.preview, 28)
            draft.custom = ""
            draft.step(-1, from: 10)
            XCTAssertEqual(draft.preview, 10)
            draft.custom = "96"
            draft.step(1, from: 16)
            XCTAssertEqual(draft.preview, 96)
        }

        func testLiveSizeDoesNotWriteUntilChosen() throws {
            for action in [FolioAction.note, .text] {
                let session = try XCTUnwrap(FolioSession())
                let canvas = FolioMetalView(session: session, activate: {})
                canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
                session.send(try XCTUnwrap(action.placement), at: CGPoint(x: 90, y: 80))
                session.send(FolioCommit)
                canvas.beginTextEditing()
                let input = try XCTUnwrap(canvas.inlineEditor?.input)
                input.insertText("Size", replacementRange: NSRange(location: 0, length: 0))
                let selection = NSRange(location: 1, length: 2)
                input.setSelectedRange(selection)
                let target = try XCTUnwrap(session.styleTarget)
                let original = session.drawing
                let initialFont = input.font?.pointSize
                var writes = 0
                session.save = { _ in writes += 1 }
                for value in [96, 33, 12] {
                    session.previewSize(value, for: target)
                    canvas.positionEditor()
                    XCTAssertEqual(
                        (input.textStorage?.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)?.pointSize,
                        CGFloat(value))
                    XCTAssertEqual(input.font?.pointSize, initialFont)
                    XCTAssertEqual(input.selectedRange(), selection)
                    XCTAssertEqual(session.drawing, original)
                }
                session.previewSize(nil, for: target)
                canvas.positionEditor()
                XCTAssertEqual(input.font?.pointSize, initialFont)
                XCTAssertEqual(writes, 0)
                session.previewSize(64, for: target)
                session.perform(.pen)
                session.previewSize(nil, for: target)
                session.perform(.select)
                XCTAssertEqual(session.status.style?.size, Int(try XCTUnwrap(initialFont)))
                XCTAssertEqual(writes, 0)
                session.previewSize(27, for: target)
                session.changeStyle(\.size, to: 27, for: target)
                XCTAssertEqual(writes, 1)
                XCTAssertEqual(session.status.style?.size, 27)
                let committed = session.drawing
                session.perform(.undo)
                XCTAssertEqual(session.drawing, original)
                session.perform(.redo)
                XCTAssertEqual(session.drawing, committed)
                session.previewSize(35, for: target)
                XCTAssertNil(session.status.style)
                XCTAssertNil(session.failure)
            }
        }

        func testFontListsInBothAppearances() throws {
            let session = try XCTUnwrap(FolioSession())
            session.perform(.note)
            let target = try XCTUnwrap(session.styleTarget)
            for dark in [false, true] {
                let content = HStack(alignment: .top, spacing: 12) {
                    FolioFontList(selected: .serif) { _ in }
                        .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    FolioSizeList(session: session, target: target, original: 16, preview: .constant(nil)) {}
                        .background(.background, in: RoundedRectangle(cornerRadius: 10))
                }.padding(12).background(.gray.opacity(0.2))
                let host = NSHostingView(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.layoutSubtreeIfNeeded()
                XCTAssertLessThan(host.bounds.width, 400)
                XCTAssertGreaterThan(host.bounds.height, 250)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    let name = dark ? "fonts-dark.png" : "fonts-light.png"
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                }
            }
        }

        func testInspectorLayout() throws {
            for action in [FolioAction.note, .text, .pen, .rectangle] {
                let s = try XCTUnwrap(FolioSession())
                s.perform(action)
                let target = try XCTUnwrap(s.styleTarget)
                if action == .text {
                    s.toggleEmphasis(.bold, for: target)
                    s.toggleEmphasis(.underline, for: target)
                    XCTAssertFalse(s.status.canUndo)
                }
                let width: CGFloat = action == .text ? 620 : 480
                let style = try XCTUnwrap(s.style(for: target))
                let host = NSHostingView(
                    rootView: VStack(spacing: 10) {
                        FolioInspector(session: s, target: target, style: style)
                        FolioToolbar(session: s, activate: {}).padding(7).background(
                            .background, in: RoundedRectangle(cornerRadius: 17))
                    }.frame(width: width, height: 150).background(Color.gray.opacity(0.15)))
                host.frame = NSRect(x: 0, y: 0, width: width, height: 150)
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent(target.kind.rawValue + ".png"))
                }
            }
        }
    }
#endif
