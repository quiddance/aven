import AppKit
import CoreText
import EidosHost

// Synthetic hidden-guest check. References: AvenUI/PageFindBar.swift and docs/UI_BEHAVIOR.md
// (macOS Find in Page). The host supplies no field styling or accessibility overrides.
@_silgen_name("aven_find_presented_create") func makePresentation() -> OpaquePointer?

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL Find presentation: \(reason)\n".utf8))
    exit(1)
}

@MainActor
func checkPresentation() async {
    let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let icons = folder.appendingPathComponent("AvenIcons.ttf").resolvingSymlinksInPath()
    guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("LICENSE").path),
        CTFontManagerRegisterFontsForURL(icons as CFURL, .process, nil)
    else { fail("missing license or icon font registration") }
    defer { CTFontManagerUnregisterFontsForURL(icons as CFURL, .process, nil) }

    guard let app = makePresentation() else { fail("missing presentation surface") }
    let host = EidosHost(application: app, registry: EidosNativeRegistry())
    host.onIntent = { _ in fail("programmatic update leaked an intent") }
    let frame = NSRect(x: 0, y: 0, width: 360, height: 40)
    let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host.root
    host.lifecycle(0)
    host.resize(frame.size)
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)

    func waitFor(_ name: String, _ ready: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !ready() {
            if ContinuousClock.now >= deadline { fail("timeout waiting for \(name)") }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    func checkIcons() {
        let buttons = descendants(host.root).compactMap { $0 as? NSButton }
        // Regular chevron.up, chevron.down and xmark from platforms/desktop/icons/aven_font_icons.h.
        let expected: [(String, String, UniChar)] = [
            ("find.previous", "Find Previous", 0xF066), ("find.next", "Find Next", 0xF05D),
            ("find.close", "Close Find", 0xF1EC),
        ]
        func iconFailure(_ message: String) -> Never {
            var lines = [message]
            func describe(_ view: NSView, depth: Int) {
                guard lines.count < 32 else { return }
                var info =
                    String(repeating: " ", count: depth) + "\(type(of: view)) frame=\(view.frame) bounds=\(view.bounds)"
                info += " hidden=\(view.isHiddenOrHasHiddenAncestor) alpha=\(view.alphaValue)"
                if let button = view as? NSButton {
                    let id = button.accessibilityIdentifier()
                    let label = button.accessibilityLabel() ?? "-"
                    let peer = button.cell?.accessibilityLabel() ?? "-"
                    info += " id=\(id) label=\(label) cellLabel=\(peer) enabled=\(button.isEnabled)"
                }
                if let field = view as? NSTextField, !field.isEditable {
                    info += " units=\(field.stringValue.utf16.prefix(8).map { String($0, radix: 16) })"
                    if let font = field.font {
                        let url = CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL
                        let exact = url?.resolvingSymlinksInPath().path == icons.path
                        info += " family=\(font.familyName ?? "-") name=\(font.fontName) size=\(font.pointSize)"
                        info += " hasURL=\(url != nil) matchingFile=\(exact)"
                    } else {
                        info += " font=nil"
                    }
                }
                lines.append(info)
                for child in view.subviews { describe(child, depth: depth + 1) }
            }
            describe(host.root, depth: 0)
            fail(lines.joined(separator: "\n"))
        }
        for (id, label, code) in expected {
            guard let button = buttons.first(where: { $0.accessibilityIdentifier() == id }),
                button.accessibilityLabel() == label, button.bounds.size == CGSize(width: 24, height: 24),
                let icon = descendants(button).compactMap({ $0 as? NSTextField }).first,
                !icon.isHiddenOrHasHiddenAncestor, icon.stringValue.utf16.count == 1,
                var unit = icon.stringValue.utf16.first, let font = icon.font,
                font.familyName == "Aven Interface Icons", font.pointSize == 16,
                let source = CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL,
                source.resolvingSymlinksInPath().path == icons.path
            else { iconFailure("icon layout, label or font: " + id) }
            var glyph: CGGlyph = 0
            var referenceCode = code
            var referenceGlyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(font as CTFont, &unit, &glyph, 1), glyph != 0,
                CTFontGetGlyphsForCharacters(font as CTFont, &referenceCode, &referenceGlyph, 1),
                referenceGlyph == glyph
            else { iconFailure("missing or incorrect glyph: " + id) }
            print(id, font.fontName, String(unit, radix: 16), "glyph", glyph)
        }
    }

    func field(_ id: String, in view: NSView) -> NSTextField? {
        if view.accessibilityIdentifier() == id { return view as? NSTextField }
        for child in view.subviews {
            if let result = field(id, in: child) { return result }
        }
        return nil
    }

    func snapshot(_ count: String, spoken: String? = nil, query: String? = nil, select: Bool = false) async {
        var state: [String: Any] = [
            "count": count, "previous": !count.isEmpty, "next": !count.isEmpty, "close": true, "select_all": select,
        ]
        if let spoken { state["spoken_count"] = spoken }
        if let query { state["replace_query"] = query }
        guard let data = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(data) else {
            fail("rejected snapshot for \(count)")
        }
        for _ in 0..<3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        window.displayIfNeeded()
    }

    await waitFor("active guest window") { NSApp.isActive && window.isKeyWindow }
    await snapshot("", query: "")
    guard let query = field("find.query", in: host.root), let count = field("find.count", in: host.root),
        count.isHiddenOrHasHiddenAncestor
    else { fail("initial field or hidden count") }
    guard query.isEditable, !query.isBezeled, !query.isBordered, !query.drawsBackground, query.focusRingType == .none,
        query.font?.pointSize == 13, let cell = query.cell
    else { fail("plain 13-point editable field") }

    func checkCount(_ visible: String, _ spoken: String) {
        guard field("find.count", in: host.root) === count, !count.isHiddenOrHasHiddenAncestor,
            count.stringValue == visible, count.accessibilityLabel() == spoken
        else {
            fail("count \(visible) visible=\(count.stringValue) controlLabel=\(count.accessibilityLabel() ?? "-")")
        }
        var seen = Set<ObjectIdentifier>()
        func peerLabel(_ node: AnyObject) -> String? {
            guard seen.insert(ObjectIdentifier(node)).inserted, let ax = node as? NSAccessibilityProtocol else {
                return nil
            }
            if node === count || node === count.cell { return ax.accessibilityLabel() ?? "<unlabeled>" }
            for child in NSAccessibility.unignoredChildren(from: ax.accessibilityChildren() ?? []) {
                if let result = peerLabel(child as AnyObject) { return result }
            }
            return nil
        }
        let exposed = peerLabel(window) ?? "<missing>"
        print("Count visible=\(visible) controlLabel=\(spoken) exposedLabel=\(exposed)")
    }

    let sample = "A🔎日本語"
    let full = NSRange(location: 0, length: sample.utf16.count)
    await snapshot("1 of 2", spoken: "Match 1 of 2", query: sample, select: true)
    await waitFor("Unicode selection") {
        guard let editor = query.currentEditor() as? NSTextView else { return false }
        return window.firstResponder === editor && editor.string == sample && editor.selectedRange() == full
    }
    checkIcons()
    checkCount("1 of 2", "Match 1 of 2")
    guard let font = count.font, font.pointSize == 12 else { fail("12-point result font") }
    let reference = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    let widths = (0...9).map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
    guard
        font.fontName == reference.fontName,
        widths.allSatisfy({ abs($0 - widths[0]) < 0.01 })
    else { fail("medium tabular count font \(font.fontName)") }

    guard let editor = query.currentEditor() as? NSTextView, editor.font?.pointSize == 13 else { fail("editor font") }
    let start = NSRange(location: 0, length: 0)
    editor.setSelectedRange(start)
    let drawing = cell.drawingRect(forBounds: query.bounds)
    let screen = editor.firstRect(forCharacterRange: start, actualRange: nil)
    let caret = query.convert(window.convertFromScreen(screen), from: nil)
    print("Field bounds=\(query.bounds) drawing=\(drawing) caret=\(caret)")
    guard drawing.width > 0, abs(drawing.minX) < 0.5, abs(drawing.maxX - query.bounds.maxX) < 0.5,
        abs(drawing.midY - query.bounds.midY) < 0.5, caret.height > 0,
        drawing.insetBy(dx: -1, dy: -1).contains(NSPoint(x: caret.minX, y: caret.midY))
    else {
        fail("zero horizontal insets, centered text or leading caret bounds")
    }

    await snapshot("2 of 2", spoken: "Match 2 of 2")
    checkCount("2 of 2", "Match 2 of 2")
    await snapshot("2 of 2", spoken: "Second match")
    checkCount("2 of 2", "Second match")
    guard window.firstResponder === editor, editor.string == sample, editor.selectedRange() == start else {
        fail("count-only update disturbed the editor")
    }
    await snapshot("0 of 0", spoken: "Match 0 of 0", select: true)
    checkCount("0 of 0", "Match 0 of 0")
    await waitFor("repeat selection") { window.firstResponder === editor && editor.selectedRange() == full }
    await snapshot("", query: "")
    guard count.isHiddenOrHasHiddenAncestor, editor.string.isEmpty, field("find.query", in: host.root) === query else {
        fail("clearing Find did not preserve the field and hide the count")
    }
    guard host.close() == nil else { fail("surface teardown") }
    window.close()
    print("PASS Find native field, caret, count updates, selection and quiet snapshots")
}

guard CommandLine.arguments.dropFirst() == ["--guest-presentation"] else {
    fail("requires --guest-presentation in guest")
}
let application = NSApplication.shared
application.setActivationPolicy(.regular)
Task { @MainActor in
    await checkPresentation()
    exit(0)
}
application.run()
