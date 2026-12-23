#if AVEN_FOLIO
    import AppKit
    import AvenCore
    import AvenKit
    import CAvenFolio

    // AppKit owns input, undo, accessibility and composition. The canvas keeps
    // drawing the same glyphs, wrap and selection in both modes.
    final class FolioTextView: NSTextView {
        weak var canvas: FolioMetalView?
        var reveal = false
        var caret: CGRect?
        private var dragAnchor: NSRange?
        private var clicks = 0
        override var shouldDrawInsertionPoint: Bool { false }
        override func draw(_ dirtyRect: NSRect) {}

        // AppKit may scroll its private text layout. Pointer and IME coordinates
        // always use the fixed, rotated clip and the canvas's painted layout.
        private func hit(_ point: NSPoint, count: Int) -> (NSRange, NSSelectionAffinity)? {
            guard let canvas, let clip = enclosingScrollView?.contentView else { return nil }
            let local = clip.convert(point, from: self)
            var result = [Int](repeating: 0, count: 3)
            guard
                aven_folio_text_hit(
                    canvas.session.handle, local.x - clip.bounds.minX, local.y - clip.bounds.minY, count, &result),
                result[0] + result[1] <= (string as NSString).length
            else { return nil }
            return (NSRange(location: result[0], length: result[1]), result[2] == 1 ? .upstream : .downstream)
        }

        override func characterIndexForInsertion(at point: NSPoint) -> Int {
            hit(point, count: 1)?.0.location ?? super.characterIndexForInsertion(at: point)
        }

        override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
            guard let caret, let window, let clip = enclosingScrollView?.contentView else {
                return super.firstRect(forCharacterRange: range, actualRange: actualRange)
            }
            actualRange?.pointee = selectedRange()
            let rect = caret.offsetBy(dx: clip.bounds.minX, dy: clip.bounds.minY)
            return window.convertToScreen(clip.convert(rect, to: nil))
        }

        override func mouseDown(with event: NSEvent) {
            dragAnchor = nil
            clicks = event.clickCount
            let point = convert(event.locationInWindow, from: nil)
            guard !hasMarkedText(), let (range, affinity) = hit(point, count: clicks) else {
                super.mouseDown(with: event)
                return
            }
            window?.makeFirstResponder(self)
            if event.modifierFlags.contains(.shift) {
                let old = selectedRange()
                let start = range.location < old.location ? NSMaxRange(old) : old.location
                dragAnchor = NSRange(location: start, length: 0)
            } else {
                dragAnchor = range
            }
            select(range, affinity: affinity)
        }

        private func select(_ range: NSRange, affinity: NSSelectionAffinity) {
            guard let dragAnchor else { return }
            setSelectedRange(NSUnionRange(dragAnchor, range), affinity: affinity, stillSelecting: false)
            canvas?.needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard dragAnchor != nil else { super.mouseDragged(with: event); return }
            if let (range, affinity) = hit(convert(event.locationInWindow, from: nil), count: clicks) {
                select(range, affinity: affinity)
            }
        }

        override func mouseUp(with event: NSEvent) {
            if dragAnchor == nil { super.mouseUp(with: event) }
            dragAnchor = nil
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            reveal = true
            canvas?.needsDisplay = true
        }

        override func unmarkText() {
            super.unmarkText()
            changed?(string)
            replacement = nil
            canvas?.needsDisplay = true
        }

        var finish: (() -> Void)?
        var toggleEmphasis: ((FolioEmphasis) -> Void)?
        var changed: ((String) -> Void)?
        private(set) var replacement: NSRange?

        override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
            guard super.shouldChangeText(in: range, replacementString: replacementString) else { return false }
            if replacementString != nil && !hasMarkedText() { replacement = range }
            return true
        }

        // Use a one-sided offset so a bottom-aligned label doesn't create
        // a second, scrollable blank area below the last line.
        var labelOffset: CGFloat = 0 {
            didSet {
                guard labelOffset != oldValue else { return }
                invalidateTextContainerOrigin()
                needsDisplay = true
            }
        }

        override var textContainerOrigin: NSPoint {
            var point = super.textContainerOrigin
            point.y += labelOffset
            return point
        }

        private let history = UndoManager()
        override var undoManager: UndoManager? { history }

        override func didChangeText() {
            super.didChangeText()
            reveal = true
            canvas?.needsDisplay = true
            if !hasMarkedText() {
                changed?(string)
                replacement = nil
            }
        }

        override func cancelOperation(_ sender: Any?) {
            if hasMarkedText() { super.cancelOperation(sender) } else { finish?() }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if window?.firstResponder === self && handleInlineShortcut(event) { return true }
            return super.performKeyEquivalent(with: event)
        }

        private func handleInlineShortcut(_ event: NSEvent) -> Bool {
            guard event.type == .keyDown, event.modifierFlags.contains(.command),
                let toggleEmphasis, !hasMarkedText()
            else { return false }
            let binding = ShortcutKeyboard.shared.layout.binding(for: event)
            if binding == ShortcutBinding("z") {
                if history.canUndo { history.undo() }
                return true
            }
            if binding == ShortcutBinding("z", [.command, .shift]) {
                if history.canRedo { history.redo() }
                return true
            }
            guard let option = FolioEmphasis.allCases.first(where: { $0.shortcut == binding }) else { return false }
            if !event.isARepeat { toggleEmphasis(option) }
            return true
        }

        override func keyDown(with event: NSEvent) {
            if handleInlineShortcut(event) { return }
            if event.keyCode == 36 && event.modifierFlags.contains(.command) && !hasMarkedText() {
                finish?()
            } else {
                let prior = selectedRange()
                super.keyDown(with: event)
                if selectedRange() != prior {
                    reveal = true
                    canvas?.needsDisplay = true
                }
            }
        }
    }

    private final class FolioCaret: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    final class FolioInlineEditor: NSObject, NSTextViewDelegate {
        private let cursor = FolioCaret()
        private var previousAngle: Double?
        let container = NSScrollView()
        let input = FolioTextView(frame: .zero)
        let id: UInt32
        private let alignsVertically: Bool
        private var previous: FolioStyle?
        private var previousRuns: [FolioSession.TextRun] = []
        private var previousZoom: CGFloat = 0
        private var previousBounds: CGRect?
        private var lastSelection: NSRange?

        private var restoring = false

        func registerHistory() {
            guard let history = input.undoManager else { return }
            let range = lastSelection ?? input.selectedRange()
            let redo = history.isUndoing
            let group = history.groupingLevel == 0
            history.enableUndoRegistration()
            defer { history.disableUndoRegistration() }
            if group { history.beginUndoGrouping() }
            history.registerUndo(withTarget: self) { editor in
                editor.restore(range, redo: redo)
            }
            if group { history.endUndoGrouping() }
        }

        private func restore(_ range: NSRange, redo: Bool) {
            guard let canvas = input.canvas, canvas.session.status.selection == id else { return }
            registerHistory()
            restoring = true
            canvas.session.send(redo ? FolioRedo : FolioUndo, at: CGPoint(x: 0, y: Int(id)))
            if let text = canvas.session.status.text, text != input.string {
                input.string = text
            }
            previous = nil
            lastSelection = nil
            let length = (input.string as NSString).length
            input.setSelectedRange(NSMaxRange(range) <= length ? range : NSRange(location: length, length: 0))
            restoring = false
            syncSelection()
            canvas.positionEditor()
            canvas.needsDisplay = true
        }

        func syncSelection(afterTyping: Bool = false) {
            guard let session = input.canvas?.session, session.status.selection == id,
                !restoring, !input.hasMarkedText(), session.status.text == input.string
            else { return }
            let range = input.selectedRange()
            guard range.location != NSNotFound, afterTyping || range != lastSelection else { return }
            lastSelection = range
            session.send(
                FolioTextSelection, at: CGPoint(x: range.location, y: NSMaxRange(range)), scale: afterTyping ? 0 : 1)
        }
        init(id: UInt32, text: String, plain: Bool, shape: Bool) {
            alignsVertically = !plain
            self.id = id
            super.init()
            container.drawsBackground = false
            container.borderType = .noBorder
            container.hasVerticalScroller = false
            container.hasHorizontalScroller = false
            container.automaticallyAdjustsContentInsets = false
            container.contentView.drawsBackground = false
            container.contentView.clipsToBounds = true
            input.isRichText = false
            input.importsGraphics = false
            input.drawsBackground = false
            // AppKit dispatches Undo, while Folio stores both the characters
            // and their formatting together in each history entry.
            input.allowsUndo = false
            input.undoManager?.disableUndoRegistration()
            input.undoManager?.groupsByEvent = false
            input.undoManager?.levelsOfUndo = 64
            input.isHorizontallyResizable = false
            input.isVerticallyResizable = true
            input.autoresizingMask = [.width]
            input.textContainerInset = .zero
            input.textContainer?.lineFragmentPadding = 0
            input.textContainer?.widthTracksTextView = true
            input.textContainer?.containerSize = NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude)
            input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            input.string = text
            input.setAccessibilityLabel(shape ? "Shape text" : plain ? "Folio text" : "Sticky note text")
            container.documentView = input
            input.delegate = self
            cursor.wantsLayer = true
            cursor.isHidden = true
            cursor.setAccessibilityElement(false)
            container.addSubview(cursor)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            syncSelection()
            input.canvas?.needsDisplay = true
        }

        func prepare(_ session: FolioSession) {
            let range = input.selectedRange()
            let marked = input.hasMarkedText() ? input.markedRange() : NSRange()
            let ranges = [range.location, NSMaxRange(range), marked.location, NSMaxRange(marked)]
            let upstream = input.selectionAffinity == .upstream
            if input.hasMarkedText() {
                input.string.utf8CString.withUnsafeBytes { bytes in
                    _ = aven_folio_input(
                        session.handle, ranges, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count - 1,
                        input.reveal, upstream)
                }
            } else {
                _ = aven_folio_input(session.handle, ranges, nil, 0, input.reveal, upstream)
            }
            input.reveal = false
        }

        var visibleCaret: CGRect? {
            guard let canvas = input.canvas, !cursor.isHidden else { return nil }
            return cursor.convert(cursor.bounds, to: canvas)
        }

        func updateCaret(_ session: FolioSession) {
            var box = [Double](repeating: 0, count: 4)
            guard aven_folio_caret(session.handle, &box) else {
                cursor.isHidden = true
                input.caret = nil
                return
            }
            let frame = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
            let moved = input.caret != frame
            input.caret = frame
            let clip = container.contentView
            let local = frame.offsetBy(dx: clip.bounds.minX, dy: clip.bounds.minY).intersection(clip.bounds)
            guard input.selectedRange().length == 0, !local.isEmpty, input.window?.firstResponder === input else {
                cursor.isHidden = true
                return
            }
            cursor.frame = clip.convert(local, to: container)
            cursor.layer?.backgroundColor = input.insertionPointColor.cgColor
            if moved || cursor.isHidden {
                cursor.isHidden = false
                cursor.layer?.removeAnimation(forKey: "blink")
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let blink = CAKeyframeAnimation(keyPath: "opacity")
                    blink.values = [1, 0, 1]
                    blink.keyTimes = [0, 0.55, 1]
                    blink.calculationMode = .discrete
                    blink.duration = 1
                    blink.repeatCount = .infinity
                    cursor.layer?.add(blink, forKey: "blink")
                }
            }
        }

        func position(frame: CGRect, zoom: CGFloat, style: FolioStyle, angle: Double, runs: [FolioSession.TextRun] = [])
        {
            // Metal and the editor share the same content area, including small notes.
            let size = NSSize(width: max(1, frame.width), height: max(1, frame.height))
            let bounds = NSRect(origin: frame.origin, size: size)
            if previousBounds != bounds || previousAngle != angle {
                previousAngle = angle
                previousBounds = bounds
                container.frameCenterRotation = 0
                container.frame = bounds
                input.minSize = .zero
                input.setFrameSize(size)
                input.minSize = size
                container.frameCenterRotation = angle * 180 / .pi
            }
            guard !input.hasMarkedText() else { return }
            defer { if alignsVertically { alignText(style.vertical, in: size) } }
            guard previous != style || previousZoom != zoom || previousRuns != runs else { return }
            previousRuns = runs
            previous = style
            previousZoom = zoom
            let attributes = attributes(for: style, zoom: zoom)
            input.defaultParagraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
            if let storage = input.textStorage {
                storage.beginEditing()
                if runs.last?.end == storage.length {
                    var start = 0
                    for run in runs {
                        storage.setAttributes(
                            self.attributes(for: run.style, zoom: zoom),
                            range: NSRange(location: start, length: run.end - start))
                        start = run.end
                    }
                } else {
                    storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
                }
                storage.endEditing()
            }
            input.typingAttributes = attributes
            input.insertionPointColor = NSColor(folioRGB: style.textColor ?? style.color)
            input.sizeToFit()
            input.scrollRangeToVisible(input.selectedRange())
        }

        private func attributes(for style: FolioStyle, zoom: CGFloat) -> [NSAttributedString.Key: Any] {
            let pointSize = CGFloat(style.size) * zoom
            let base = NSFont(name: style.font.family, size: pointSize) ?? .systemFont(ofSize: pointSize)
            var traits: NSFontTraitMask = []
            if style.bold { traits.insert(.boldFontMask) }
            if style.italic { traits.insert(.italicFontMask) }
            let font = traits.isEmpty ? base : NSFontManager.shared.convert(base, toHaveTrait: traits)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = style.align.native
            paragraph.minimumLineHeight = pointSize * 1.3
            paragraph.maximumLineHeight = pointSize * 1.3
            let color = NSColor(folioRGB: style.textColor ?? style.color)
            return [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
                .underlineStyle: style.underline ? NSUnderlineStyle.single.rawValue : 0,
                .strikethroughStyle: style.strikethrough ? NSUnderlineStyle.single.rawValue : 0,
            ]
        }

        private func alignText(_ alignment: FolioVerticalAlignment, in size: NSSize) {
            guard let layout = input.layoutManager, let text = input.textContainer else { return }
            layout.ensureLayout(for: text)
            let height = max(layout.usedRect(for: text).maxY, layout.extraLineFragmentRect.maxY)
            let space = max(0, size.height - height)
            let offset: CGFloat =
                switch alignment {
                case .top: 0
                case .middle: space / 2
                case .bottom: space
                }
            guard input.labelOffset != offset else { return }
            input.labelOffset = offset
            input.scrollRangeToVisible(input.selectedRange())
        }
    }

    extension FolioMetalView {
        func beginTextEditing() {
            guard let id = session.status.selection, let text = session.status.text else { return }
            if let editor = inlineEditor, editor.id == id { window?.makeFirstResponder(editor.input); return }
            finishTextEditing()
            session.send(FolioInline, scale: 1)
            let editor = FolioInlineEditor(
                id: id, text: text, plain: session.status.plain, shape: session.status.editingShape)
            inlineEditor = editor
            session.textEditor = editor
            editor.input.canvas = self
            editor.input.changed = { [weak self] value in
                guard let self, session.status.selection == id, session.status.text != value else { return }
                if let range = inlineEditor?.input.replacement, range.location != NSNotFound {
                    session.send(FolioText, at: CGPoint(x: range.location, y: NSMaxRange(range)), scale: 2, text: value)
                } else {
                    session.send(FolioText, text: value)
                }
                inlineEditor?.syncSelection(afterTyping: true)
                needsDisplay = true
            }
            editor.input.toggleEmphasis = { [weak self] option in
                guard let self, let target = session.styleTarget, target.id == id else { return }
                session.toggleEmphasis(option, for: target)
                positionEditor()
            }
            editor.input.finish = { [weak self] in
                self?.finishTextEditing()
                if let self { window?.makeFirstResponder(self) }
            }
            setAccessibilityElement(false)
            addSubview(editor.container)
            positionEditor()
            window?.makeFirstResponder(editor.input)
            editor.input.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            editor.input.reveal = false
            needsDisplay = true
        }

        func positionEditor() {
            guard let editor = inlineEditor else { return }
            var box = [Double](repeating: 0, count: 5)
            guard editor.id == session.status.selection, let style = session.status.style,
                aven_folio_text_frame(session.handle, &box)
            else {
                finishTextEditing()
                return
            }
            editor.position(
                frame: CGRect(x: box[0], y: box[1], width: box[2], height: box[3]), zoom: box[4], style: style,
                angle: session.status.angle ?? 0, runs: session.status.textRuns)
        }

        func finishTextEditing() {
            guard let editor = inlineEditor else { return }
            inlineEditor = nil
            if editor.input.hasMarkedText() { editor.input.unmarkText() }
            editor.input.changed?(editor.input.string)
            session.textEditor = nil
            editor.input.canvas = nil
            editor.input.changed = nil
            editor.input.toggleEmphasis = nil
            editor.input.finish = nil
            editor.container.removeFromSuperview()
            session.send(FolioInline, scale: 0)
            setAccessibilityElement(true)
            needsDisplay = true
        }
    }
#endif
