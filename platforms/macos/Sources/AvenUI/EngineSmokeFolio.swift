#if AVEN_FOLIO
    import AppKit
    import AvenBridge
    import AvenKit
    import CAvenFolio

    extension EngineSmoke {
        func checkFolioSplit() async {
            guard Self.isHeadless, let library = shortcutStore.folios, let blank = FolioSession() else {
                finish(error: "Missing hidden Folio workspace")
                return
            }
            let url = fixture.appendingPathComponent("glance-colors")
            shortcutStore.navigate(url.absoluteString)
            guard await waitFor({ self.shortcutStore.selectedPage?.title == "Aven color fixture" }),
                let source = shortcutStore.selectedTab?.id, let page = shortcutStore.selectedPage,
                let id = try? library.create(drawing: blank.drawing)
            else { finish(error: "Could not prepare split"); return }
            shortcutStore.renameFolio(id, title: "Color study")
            shortcutStore.showCommandBar(addingSplit: true)
            guard shortcutStore.matchingFolios("folio color", split: true).first?.id == id,
                shortcutStore.openFolio(id, split: true), shortcutStore.visibleTabIDs.contains(source)
            else { finish(error: "Could not add Folio to split"); return }
            func find(_ view: NSView?) -> FolioMetalView? {
                if let canvas = view as? FolioMetalView { return canvas }
                for child in view?.subviews ?? [] {
                    if let match = find(child) { return match }
                }
                return nil
            }
            page.setVisible(true)
            guard
                await waitFor({
                    self.window.contentView?.layoutSubtreeIfNeeded()
                    return find(self.window.contentView) != nil && page.hasDisplayFrame == true
                        && !page.screenshotViewport.isEmpty
                }), let canvas = find(window.contentView)
            else {
                finish(error: "Missing split canvas or Chromium surface")
                return
            }
            checks.append("folio-command-split")
            let session = canvas.session
            func strip(_ view: NSView?) -> SplitTileControls.ControlStrip? {
                if let controls = view as? SplitTileControls.ControlStrip, controls.tabID == session.folioTabID {
                    return controls
                }
                for child in view?.subviews ?? [] {
                    if let match = strip(child) { return match }
                }
                return nil
            }
            // The canvas fills the tile beneath a single header and a hairline divider.
            guard
                await waitFor({
                    guard let controls = strip(self.window.contentView) else { return false }
                    let header = controls.grip.tileFrame.height - canvas.bounds.height
                    let center = canvas.convert(controls.bounds, from: controls)
                    return abs(header - FolioPane.headerHeight) <= 1
                        && abs(center.midY + FolioPane.headerHeight / 2) <= 1
                        && abs(center.midX - canvas.bounds.midX) <= 1
                })
            else { finish(error: "Split controls outside Folio header or unexpected top gap"); return }
            checks.append("folio-split-header")
            let board = shortcutStore.pasteboard
            guard board.name != NSPasteboard.Name.general else { finish(error: "Missing isolated pasteboard"); return }
            defer { board.clearContents() }
            let provider = "https://youtu.be/abcdefghijk?si=sample"
            board.clearContents()
            board.setString(provider, forType: .URL)
            let point = CGPoint(x: 150, y: 160)
            guard canvas.drop.enter(board, operations: .link, source: page.nativeView, in: canvas) == .link,
                canvas.drop.accept(board, at: point, in: canvas),
                let dropped = session.selectedMedia, dropped.kind == .youtube
            else { finish(error: "Provider drop became a page"); return }
            session.send(FolioUndo)
            board.clearContents()
            board.setString(provider, forType: .string)
            guard canvas.pasteContent(from: board), session.selectedMedia == dropped
            else { finish(error: "Provider paste differed from drop"); return }
            session.send(FolioUndo)
            checks.append("folio-provider-parity")
            for target in [url, fixture.appendingPathComponent("folio.png")] {
                board.clearContents()
                board.setString(target.absoluteString, forType: .URL)
                let operation: NSDragOperation = target == url ? .link : .copy
                guard canvas.drop.enter(board, operations: operation, source: page.nativeView, in: canvas) == operation,
                    canvas.drop.accept(board, at: CGPoint(x: 150, y: 160), in: canvas),
                    await waitFor({ !session.importing }), let item = session.selectedMedia,
                    let file = item.file(in: session.mediaDirectory),
                    await FolioPixels.decode(item, file: file) != nil
                else { finish(error: session.mediaError ?? "Could not place dropped media"); return }
                var controls = [Double](repeating: 0, count: 5)
                guard let selected = session.status.selection,
                    aven_folio_player_controls(session.handle, &controls)
                else { finish(error: "Missing media controls"); return }
                let grip = CGPoint(x: controls[0] + controls[2], y: controls[1] + controls[3] / 2)
                guard session.send(FolioBeginTransform, at: grip)
                else { finish(error: "Missing media handle"); return }
                session.send(FolioMoveTransform, at: CGPoint(x: grip.x + 45, y: grip.y), scale: 0)
                session.send(FolioCommit)
                guard let resized = session.selectedMedia, resized.width > item.width, resized.height == item.height,
                    resized.source == item.source, let saved = library.entry(id)?.drawing,
                    FolioSession(saved)?.status.media[String(selected)] == resized
                else { finish(error: "Could not resize and reopen media"); return }
                if target == url {
                    guard item.kind == .page, let cache = FolioLinkCache.read(file),
                        cache.url == url, cache.response?.isEmpty == false,
                        let preview = cache.preview, let frame = NSBitmapImageRep(data: preview),
                        frame.pixelsWide > 50, frame.pixelsHigh > 50,
                        let red = frame.colorAt(x: frame.pixelsWide / 12, y: frame.pixelsHigh / 2)?.usingColorSpace(
                            .sRGB),
                        red.redComponent > 0.8, red.greenComponent < 0.2,
                        let blue = frame.colorAt(x: frame.pixelsWide * 5 / 12, y: frame.pixelsHigh / 2)?
                            .usingColorSpace(.sRGB),
                        blue.blueComponent > 0.8, blue.redComponent < 0.2
                    else { finish(error: "Missing link body or viewport"); return }
                    checks.append("folio-viewport-cache")
                } else {
                    guard item.kind == .image, let drawing = library.entry(id)?.drawing,
                        FolioSession(drawing)?.status.count == 2
                    else { finish(error: "Missing cached image on reopen"); return }
                    checks.append("folio-image-cache")
                }
            }
            let pasted = fixture.appendingPathComponent("folio-page")
            board.clearContents()
            board.setString(pasted.absoluteString, forType: .URL)
            guard !canvas.pasteContent(from: board) else { finish(error: "Pasted over selection"); return }
            board.setString("Read more", forType: NSPasteboard.PasteboardType("public.url-name"))
            guard canvas.drop.enter(board, operations: .link, source: page.nativeView, in: canvas) == .link,
                canvas.drop.accept(board, at: point, in: canvas),
                let loading = session.loadingCard, loading.superview === canvas, loading.hitTest(.zero) == nil,
                session.status.count == 2, await waitFor({ !session.importing }, iterations: 120),
                loading.superview == nil, session.loadingCard == nil,
                let link = session.selectedMedia, link.kind == .page, link.name == "Field notes",
                let savedLink = link.file(in: session.mediaDirectory), let destination = FolioLinkCache.read(savedLink),
                destination.url == pasted, destination.summary == "A local study", let artwork = destination.preview,
                let frame = NSBitmapImageRep(data: artwork), frame.pixelsWide >= 1024,
                let green = frame.colorAt(x: frame.pixelsWide / 4, y: 100)?.usingColorSpace(.sRGB),
                green.greenComponent > 0.6, green.redComponent < 0.2,
                let gold = frame.colorAt(x: frame.pixelsWide * 3 / 4, y: 100)?.usingColorSpace(.sRGB),
                gold.redComponent > 0.8, gold.blueComponent < 0.2, page.url == url
            else { finish(error: session.mediaError ?? "Dropped link used the referring page"); return }
            session.send(FolioUndo)
            guard session.status.count == 2 else { finish(error: "Could not undo link drop"); return }
            checks.append("folio-drop-destination")
            board.clearContents()
            board.setString(pasted.absoluteString, forType: .string)
            session.send(FolioClearSelection)
            guard canvas.pasteContent(from: board), await waitFor({ !session.importing }),
                let card = session.selectedMedia, card.kind == .page, card.name == "Field notes",
                let file = card.file(in: session.mediaDirectory), let cached = FolioLinkCache.read(file),
                cached.url == pasted, cached.summary == "A local study", let preview = cached.preview,
                preview == artwork, await FolioPixels.decode(card, file: file) != nil
            else { finish(error: session.mediaError ?? "Missing pasted page preview"); return }
            session.send(FolioUndo)
            guard session.status.count == 2 else { finish(error: "Could not undo paste"); return }
            checks.append("folio-paste-preview")
            guard let image = NSImage(data: preview), let tiff = image.tiffRepresentation,
                window.makeFirstResponder(canvas), window.firstResponder === canvas,
                let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "v",
                    charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)
            else { finish(error: "Missing paste fixture or canvas focus"); return }
            let paste = #selector(canvas.pasteOnCanvas(_:))
            let menu = NSMenuItem(title: "Paste", action: paste, keyEquivalent: "v")
            for shortcut in [false, true] {
                board.clearContents()
                board.setData(shortcut ? tiff : preview, forType: shortcut ? .tiff : .png)
                guard canvas.validateMenuItem(menu),
                    shortcut ? canvas.performKeyEquivalent(with: key) : NSApp.sendAction(paste, to: canvas, from: menu),
                    await waitFor({ !session.importing }), let inserted = session.selectedMedia,
                    inserted.kind == .image, let saved = inserted.file(in: session.mediaDirectory),
                    await FolioPixels.decode(inserted, file: saved) != nil,
                    let drawing = library.entry(id)?.drawing, FolioSession(drawing)?.status.count == 3
                else { finish(error: session.mediaError ?? "Image paste failed, shortcut \(shortcut)"); return }
                session.send(FolioUndo)
            }
            checks.append("folio-image-paste")
            session.send(FolioDiamond, at: CGPoint(x: 36, y: 60))
            session.send(FolioMove, at: CGPoint(x: 320, y: 320))
            session.send(FolioCommit)
            session.send(FolioText, text: "Folio")
            let labeled = session.drawing
            canvas.beginTextEditing()
            defer { canvas.finishTextEditing() }
            guard let editor = canvas.inlineEditor, window.firstResponder === editor.input else {
                finish(error: "Missing Folio input client")
                return
            }
            canvas.draw(canvas.bounds)
            guard let end = editor.input.caret, end.height > 0, let visible = editor.visibleCaret,
                abs(visible.midY - 190) <= 2,
                abs(end.midY - editor.container.bounds.midY) <= 2, session.drawing == labeled
            else { finish(error: "Missing or displaced diamond caret"); return }
            let clip = editor.container.contentView
            let finalGlyph = clip.convert(CGPoint(x: end.minX - 1, y: end.midY), to: editor.input)
            guard editor.input.characterIndexForInsertion(at: finalGlyph) == 5 else {
                finish(error: "Folio hit test missed the final glyph")
                return
            }
            // A click just inside the first glyph uses the painted line's own coordinates.
            let firstGlyph = CGPoint(x: 2 * 178 - visible.minX + 1, y: visible.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: canvas.convert(firstGlyph, to: nil), modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                else { finish(error: "Missing Folio click"); return }
                if type == .leftMouseDown {
                    editor.input.mouseDown(with: event)
                } else {
                    editor.input.mouseUp(with: event)
                }
            }
            canvas.draw(canvas.bounds)
            guard let start = editor.input.caret, start.minX < end.minX, abs(start.minY - end.minY) < 0.01 else {
                finish(error: "Folio caret moved off baseline")
                return
            }
            editor.input.insertText("A", replacementRange: NSRange(location: 0, length: 0))
            canvas.draw(canvas.bounds)
            let edited = session.drawing
            canvas.finishTextEditing()
            guard edited != labeled, session.status.text == "AFolio", session.drawing == edited else {
                finish(error: "Folio text changed on blur")
                return
            }
            checks.append("folio-inline-layout")
            canvas.beginTextEditing()
            guard let input = canvas.inlineEditor?.input, let target = session.styleTarget else {
                finish(error: "Folio text controls missing")
                return
            }
            input.setSelectedRange(NSRange(location: 1, length: 3))
            session.changeStyle(\.font, to: .baskerville, for: target)
            session.toggleEmphasis(.bold, for: target)
            canvas.draw(canvas.bounds)
            guard session.status.textRuns.map(\.end) == [1, 4, 6],
                session.status.style?.font == .baskerville,
                input.selectedRange() == NSRange(location: 1, length: 3)
            else {
                finish(error: "Folio inline formatting escaped its selection")
                return
            }
            let rich = session.drawing
            input.undoManager?.undo()
            guard session.drawing != rich, input.selectedRange() == NSRange(location: 1, length: 3) else {
                finish(error: "Folio inline undo lost the selection")
                return
            }
            input.undoManager?.redo()
            guard session.drawing == rich else {
                finish(error: "Folio inline redo lost the formatting")
                return
            }
            input.setSelectedRange(NSRange(location: 4, length: 2))
            guard session.status.style?.font != .baskerville, session.drawing == rich else {
                finish(error: "Folio adjacent text changed")
                return
            }
            canvas.finishTextEditing()
            checks.append("folio-rich-text")
            finish(error: nil)
        }
    }
#endif
