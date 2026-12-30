import AppKit
import CoreText
import EidosHost

// AvenUI/PageFindBar.swift hides the magnifier from accessibility and gives the
// visible count a separate label. Inspect AppKit's exposed cells, without VoiceOver.
@_silgen_name("aven_find_presented_create") func makePresentation() -> OpaquePointer?

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL Find accessibility: \(reason)\n".utf8))
    exit(1)
}

@MainActor
func verify() async {
    let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let icons = folder.appendingPathComponent("AvenIcons.ttf").resolvingSymlinksInPath()
    guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("LICENSE").path),
        CTFontManagerRegisterFontsForURL(icons as CFURL, .process, nil)
    else { fail("missing license or icon font registration") }
    defer { CTFontManagerUnregisterFontsForURL(icons as CFURL, .process, nil) }

    guard let app = makePresentation() else { fail("presentation factory") }
    let host = EidosHost(application: app, registry: EidosNativeRegistry())
    host.onIntent = { _ in fail("unexpected intent") }
    let frame = NSRect(x: 0, y: 0, width: 360, height: 40)
    let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host.root
    host.lifecycle(0)
    host.resize(frame.size)
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    let deadline = ContinuousClock.now + .seconds(5)
    while !NSApp.isActive || !window.isKeyWindow {
        if ContinuousClock.now >= deadline { fail("guest activation timeout") }
        try? await Task.sleep(for: .milliseconds(10))
    }

    func field(_ id: String, in view: NSView) -> NSTextField? {
        if view.accessibilityIdentifier() == id { return view as? NSTextField }
        for child in view.subviews {
            if let found = field(id, in: child) { return found }
        }
        return nil
    }

    guard let icon = field("find.magnifier", in: host.root), let iconCell = icon.cell,
        let count = field("find.count", in: host.root), let countCell = count.cell,
        let query = field("find.query", in: host.root)
    else { fail("missing native fields or cells") }

    func inspect(_ visible: String, _ spoken: String?) async -> String? {
        var state: [String: Any] = ["count": visible, "previous": true, "next": true, "close": true]
        if let spoken { state["spoken_count"] = spoken } else { state["replace_query"] = "sample" }
        guard let bytes = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(bytes)
        else { fail("snapshot rejected") }
        for _ in 0..<3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        window.displayIfNeeded()
        guard window.isKeyWindow, count.stringValue == visible, !count.isHiddenOrHasHiddenAncestor,
            field("find.count", in: host.root) === count, count.cell === countCell
        else { fail("count identity or text") }

        var seen = Set<ObjectIdentifier>()
        func walk(_ node: AnyObject) {
            guard seen.insert(ObjectIdentifier(node)).inserted, let ax = node as? NSAccessibilityProtocol else {
                return
            }
            for child in NSAccessibility.unignoredChildren(from: ax.accessibilityChildren() ?? []) {
                walk(child as AnyObject)
            }
        }
        walk(window)
        guard seen.contains(ObjectIdentifier(countCell)), countCell.accessibilityRole() == .staticText else {
            fail("count cell absent from window accessibility tree")
        }
        guard icon.cell === iconCell, !seen.contains(ObjectIdentifier(icon)),
            !seen.contains(ObjectIdentifier(iconCell)),
            !icon.isAccessibilityElement(), !iconCell.isAccessibilityElement()
        else { fail("decorative glyph exposed") }
        guard icon.refusesFirstResponder, !icon.acceptsFirstResponder, !icon.canBecomeKeyView else {
            fail("magnifier entered keyboard navigation")
        }
        let label = countCell.accessibilityLabel()
        print("count=\(visible) exposed=\(label ?? "<nil>")")
        if let spoken, !spoken.isEmpty, label != spoken { fail("expected exposed label \(spoken)") }
        return label
    }

    let original = await inspect("0 of 0", nil)
    guard field("find.magnifier", in: host.root) === icon, !icon.isHiddenOrHasHiddenAncestor,
        icon.visibleRect.width > 0, icon.visibleRect.height > 0, icon.alphaValue > 0,
        icon.stringValue == "\u{E721}", let font = icon.font, font.pointSize == 16,
        font.familyName == "Aven Interface Icons",
        let url = CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL,
        url.resolvingSymlinksInPath().path == icons.path
    else { fail("magnifier visibility, text or font") }
    // Compare the compatibility code with Aven's regular magnifyingglass in aven_font_icons.h.
    let codes: [UniChar] = [0xE721, 0xF132]
    var glyphs: [CGGlyph] = [0, 0]
    guard CTFontGetGlyphsForCharacters(font as CTFont, codes, &glyphs, 2),
        glyphs[0] != 0, glyphs[0] == glyphs[1]
    else { fail("magnifier glyph mismatch") }
    guard window.makeFirstResponder(query), let editor = query.currentEditor(), window.firstResponder === editor else {
        fail("query focus unavailable")
    }
    for (visible, spoken) in [
        ("1 of 2", "Match 1 of 2"), ("2 of 2", "Match 2 of 2"),
        ("2 of 2", "Second match"), ("0 of 0", "Match 0 of 0"),
    ] {
        _ = await inspect(visible, spoken)
    }
    let cleared = await inspect("0 of 0", "")
    guard cleared == original, window.firstResponder === editor else { fail("label reset or focus preservation") }
    guard host.close() == nil else { fail("teardown") }
    window.close()
    print("PASS four exposed count updates and reset, decorative glyph \(glyphs[0]), AX and keyboard exclusion")
}

guard CommandLine.arguments.dropFirst() == ["--guest-accessibility"] else {
    fail("requires --guest-accessibility in guest")
}
let application = NSApplication.shared
application.setActivationPolicy(.regular)
Task { @MainActor in
    await verify()
    exit(0)
}
application.run()
