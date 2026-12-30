import AppKit
import CoreText
import EidosHost

// Synthetic AppKit input in the hidden guest. No system event tap or input method.
@_silgen_name("aven_find_presented_create") func makeFind() -> OpaquePointer?

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL Find keyboard: \(reason)\n".utf8))
    exit(1)
}

final class FindWindow: NSWindow {
    var dispatchingKey = false
    #if AVEN_FIND_SELECT_ALL_ON_SUBMIT
        var afterReturn: (() -> Void)?
    #endif
    var releases = 0
    var returnDowns: [Bool] = []
    var escapeDown: [Bool] = []
    var escapeReleases = 0

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown || event.type == .keyUp else { return super.sendEvent(event) }
        dispatchingKey = true
        defer { dispatchingKey = false }
        if event.keyCode == 53 {
            if event.type == .keyDown {
                guard let editor = firstResponder as? NSTextView else { fail("Escape missed editor") }
                escapeDown.append(editor.hasMarkedText())
            } else {
                escapeReleases += 1
            }
        }
        if event.keyCode == 36 && event.type == .keyDown { returnDowns.append(event.isARepeat) }
        super.sendEvent(event)
        #if AVEN_FIND_SELECT_ALL_ON_SUBMIT
            if event.type == .keyDown && event.keyCode == 36 {
                let handoff = afterReturn
                afterReturn = nil
                handoff?()
            }
        #endif
        if event.type == .keyUp && event.keyCode == 36 { releases += 1 }
    }
}

@MainActor
func waitFor(_ name: String, _ ready: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !ready() {
        if ContinuousClock.now >= deadline { fail("timeout waiting for \(name)") }
        try? await Task.sleep(for: .milliseconds(10))
    }
    // Let queued native notifications and any duplicate intents drain.
    for _ in 0..<3 {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}

@MainActor
final class FindRoot {
    let window: FindWindow
    let host: EidosHost
    let generation: Int
    var events: [Data] = []

    init(_ generation: Int, seed: String) {
        self.generation = generation
        #if AVEN_FIND_APPLE_TEMPLATES
            guard let registry = try? FindTemplates.registry() else { fail("missing Aven templates") }
        #else
            let registry = EidosNativeRegistry()
        #endif
        guard let app = makeFind() else { fail("Find factory") }
        host = EidosHost(application: app, registry: registry)
        let frame = CGRect(x: 0, y: 0, width: 360, height: 40)
        window = FindWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host.root
        host.onIntent = { [weak self] bytes in
            guard let self, !window.dispatchingKey else { fail("synchronous or retired callback") }
            events.append(bytes)
        }
        host.lifecycle(0)
        host.resize(frame.size)
        snapshot("1 of 2", seed: seed)
    }

    func field(_ id: String) -> NSTextField {
        func locate(_ view: NSView) -> NSTextField? {
            if view.accessibilityIdentifier() == id { return view as? NSTextField }
            for child in view.subviews {
                if let found = locate(child) { return found }
            }
            return nil
        }
        guard let field = locate(host.root) else { fail("missing \(id)") }
        return field
    }

    func snapshot(_ count: String, seed: String? = nil, focus: Bool = false) {
        var state: [String: Any] = [
            "generation": generation, "count": count, "select_all": focus, "previous": true, "next": true,
            "close": true,
        ]
        if let seed { state["replace_query"] = seed }
        guard let bytes = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(bytes)
        else { fail("snapshot rejected") }
    }

    func expect(_ key: String, _ value: Any) async {
        await waitFor(key) { !self.events.isEmpty }
        guard events.count == 1, let event = try? JSONSerialization.jsonObject(with: events[0]),
            let actual = try? JSONSerialization.data(withJSONObject: event, options: .sortedKeys),
            let expected = try? JSONSerialization.data(
                withJSONObject: ["generation": generation, key: value], options: .sortedKeys),
            actual == expected
        else { fail("expected exactly one scoped \(key) with matching payload") }
        events.removeAll()
    }

    #if AVEN_FIND_APPLE_TEMPLATES
        func checkEditorReuse(_ editor: NSTextView, query: NSTextField) async {
            let fill = editor.selectedTextAttributes[.backgroundColor] as? NSColor
            let ordinary = NSTextField(string: "ordinary")
            ordinary.frame = CGRect(x: 12, y: 8, width: 100, height: 24)
            host.root.addSubview(ordinary)
            defer { ordinary.removeFromSuperview() }
            guard window.makeFirstResponder(ordinary) else { fail("plain field focus") }
            await waitFor("editor handoff") { ordinary.currentEditor() === editor }
            guard query.currentEditor() == nil, editor.string == "ordinary", events.isEmpty,
                let normal = editor.selectedTextAttributes[.foregroundColor] as? NSColor,
                editor.selectedTextAttributes[.backgroundColor] as? NSColor == fill
            else { fail("plain field inherited Find selection or emitted an edit") }

            snapshot("", seed: "", focus: true)
            await waitFor("empty Find focus") { query.currentEditor() === editor && editor.string.isEmpty }
            guard !editor.hasMarkedText(), editor.selectedRange() == NSRange(location: 0, length: 0),
                editor.selectedTextAttributes[.foregroundColor] == nil,
                editor.selectedTextAttributes[.backgroundColor] as? NSColor == fill, events.isEmpty
            else { fail("empty Find selection or echoed edit") }
            guard window.makeFirstResponder(nil) else { fail("end editing") }
            await waitFor("editor release") { query.currentEditor() == nil }
            guard editor.selectedTextAttributes[.foregroundColor] as? NSColor == normal, events.isEmpty else {
                fail("selection foreground not restored on release or unexpected edit")
            }
        }
    #endif

    func close() {
        guard events.isEmpty, host.close() == nil else { fail("unexpected event or teardown failure") }
        window.close()
    }
}

// Observe native delivery without installing Aven's browser shortcut monitor.
@MainActor
func checkEscape(peer: FindRoot, marked: Bool) async {
    let root = FindRoot(marked ? 5 : 4, seed: "sample")
    let window = root.window
    window.makeKeyAndOrderFront(nil)
    await waitFor("Escape key window") { window.isKeyWindow }
    let query = root.field("find.query")
    root.snapshot("1 of 2", focus: true)
    await waitFor("Escape focus") { query.currentEditor() != nil }
    guard let editor = query.currentEditor() as? NSTextView, window.firstResponder === editor,
        !editor.hasMarkedText(), editor.string == "sample"
    else { fail("Escape setup") }
    if marked {
        editor.setMarkedText(
            "に", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 6, length: 0))
        await waitFor("Escape preedit") { editor.hasMarkedText() }
        guard editor.string == "sampleに", editor.markedRange() == NSRange(location: 6, length: 1),
            root.events.isEmpty
        else { fail("Escape preedit changed committed text") }
    }
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        guard
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
        else { fail("cannot construct Escape") }
        NSApp.postEvent(event, atStart: false)
    }
    await waitFor("Escape key up") { window.escapeReleases == 1 }
    let focused = query.currentEditor() === editor && window.firstResponder === editor
    let restored = query.stringValue == "sample" && (!focused || editor.string == "sample")
    print(
        "Escape marked=\(marked) focused=\(focused) composing=\(editor.hasMarkedText()) restored=\(restored) intents=\(root.events.count)"
    )
    guard window.escapeDown == [marked], window.isKeyWindow, root.field("find.query") === query,
        peer.window.escapeDown.isEmpty, peer.window.escapeReleases == 0, !peer.window.isKeyWindow,
        peer.events.isEmpty, peer.field("find.query").stringValue == "peer",
        peer.field("find.count").stringValue == "1 of 2"
    else { fail("Escape routing or peer isolation") }
    // Match the standalone SwiftUI PageFindBar control. This checks synthetic preedit only.
    let expectedSelection = marked ? NSRange(location: 7, length: 0) : NSRange(location: 0, length: 6)
    print("Escape selection", editor.selectedRange(), "marked range", editor.markedRange())
    guard focused, editor.hasMarkedText() == marked, restored == !marked,
        editor.string == (marked ? "sampleに" : "sample"), editor.selectedRange() == expectedSelection,
        !marked || editor.markedRange() == NSRange(location: 6, length: 1), root.events.isEmpty
    else { fail("Escape diverged from standalone PageFindBar") }
    root.close()
}

#if AVEN_FIND_SELECT_ALL_ON_SUBMIT
    @MainActor
    func checkDelayedSubmit(peer: FindRoot) async {
        let root = FindRoot(7, seed: "sample")
        let window = root.window
        window.makeKeyAndOrderFront(nil)
        await waitFor("handoff key window") { window.isKeyWindow }
        let query = root.field("find.query")
        root.snapshot("1 of 2", focus: true)
        await waitFor("handoff focus") { query.currentEditor() != nil }
        guard let editor = query.currentEditor() as? NSTextView else { fail("handoff editor") }
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        let plain = NSTextField(string: "ordinary")
        plain.frame = CGRect(x: 12, y: 8, width: 100, height: 24)
        let caret = NSRange(location: 3, length: 0)
        window.afterReturn = {
            guard root.events.isEmpty, editor.selectedRange() == NSRange(location: 0, length: 6)
            else { fail("selection must precede delayed submit") }
            root.host.root.addSubview(plain)
            guard window.makeFirstResponder(plain), plain.currentEditor() === editor else { fail("handoff") }
            editor.setSelectedRange(caret)
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
            else { fail("handoff Return") }
            NSApp.postEvent(event, atStart: false)
        }
        await waitFor("handoff release") { window.releases == 1 }
        await root.expect("submit", ["shift": false, "command": false, "control": false, "alt": false])
        guard window.returnDowns == [false], window.isKeyWindow, window.firstResponder === editor,
            plain.currentEditor() === editor, query.currentEditor() == nil, query.stringValue == "sample",
            editor.string == "ordinary", editor.selectedRange() == caret, peer.events.isEmpty,
            !peer.window.isKeyWindow, peer.field("find.query").stringValue == "peer"
        else { fail("delayed submit disturbed another editor") }
        plain.removeFromSuperview()
        root.close()
        print("PASS submit selected before delivery and preserved the next editor")
    }
#endif

@MainActor
func exercise() async {
    let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let font = directory.appendingPathComponent("AvenIcons.ttf") as CFURL
    guard FileManager.default.isReadableFile(atPath: directory.appendingPathComponent("LICENSE").path),
        CTFontManagerRegisterFontsForURL(font, .process, nil)
    else { fail("missing font or license") }
    defer { CTFontManagerUnregisterFontsForURL(font, .process, nil) }

    let peer = FindRoot(1, seed: "peer")
    peer.window.orderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    for generation in [2, 3, 6] {
        let root = FindRoot(generation, seed: "sample")
        let window = root.window
        window.makeKeyAndOrderFront(nil)
        await waitFor("key window") { NSApp.isActive && window.isKeyWindow }
        let query = root.field("find.query")
        root.snapshot("1 of 2", focus: true)
        await waitFor("Find focus") { query.currentEditor() != nil && window.firstResponder === query.currentEditor() }
        guard let editor = query.currentEditor() as? NSTextView else { fail("Find editor unavailable") }

        #if AVEN_FIND_APPLE_TEMPLATES
            guard editor.selectedRange() == NSRange(location: 0, length: "sample".utf16.count),
                editor.selectedTextAttributes[.foregroundColor] == nil, root.events.isEmpty
            else { fail("initial Find selection") }
        #endif
        func afterSubmit(_ text: String, previous: NSRange) -> NSRange {
            #if AVEN_FIND_SELECT_ALL_ON_SUBMIT
                NSRange(location: 0, length: text.utf16.count)
            #else
                previous
            #endif
        }

        func submit(shift: Bool, held: Bool = false) async {
            let text = editor.string
            let selection = editor.selectedRange()
            let releases = window.releases
            window.returnDowns.removeAll()
            for index in 0...(held ? 2 : 1) {
                let up = index == (held ? 2 : 1)
                guard
                    let event = NSEvent.keyEvent(
                        with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: shift ? .shift : [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                        isARepeat: held && index == 1, keyCode: 36)
                else { fail("cannot construct Return") }
                NSApp.postEvent(event, atStart: false)
                if up {
                    await waitFor("Return key up") { window.releases == releases + 1 }
                } else {
                    await root.expect("submit", ["shift": shift, "command": false, "control": false, "alt": false])
                }
                print(
                    "Return", generation, "shift", shift, "held", held, "phase", index, "selection",
                    editor.selectedRange())
                guard window.returnDowns == (held && index > 0 ? [false, true] : [false]),
                    window.releases == releases + (up ? 1 : 0), root.events.isEmpty,
                    window.firstResponder === editor, query.currentEditor() === editor, !editor.hasMarkedText(),
                    editor.string == text, editor.selectedRange() == afterSubmit(text, previous: selection)
                else { fail("Return dispatch, intent or selection") }
            }
        }

        let committed: String
        if generation == 6 {
            committed = "direct"
            editor.insertText(committed, replacementRange: NSRange(location: 0, length: 6))
        } else {
            for shift in [false, true] { await submit(shift: shift) }
            committed = generation == 2 ? "日本" : "中"
            let draft = generation == 2 ? "にほん" : "zhong"
            editor.setMarkedText(
                draft, selectedRange: NSRange(location: draft.utf16.count, length: 0),
                replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            let marked = editor.markedRange()
            let selection = editor.selectedRange()
            guard editor.hasMarkedText(), editor.string == draft else { fail("marked text setup") }
            #if AVEN_FIND_APPLE_TEMPLATES
                guard marked == NSRange(location: 0, length: draft.utf16.count),
                    selection == NSRange(location: draft.utf16.count, length: 0),
                    editor.selectedTextAttributes[.foregroundColor] == nil
                else { fail("marked selection or foreground") }
            #endif
            root.snapshot("2 of 2")
            await waitFor("count update") { root.field("find.count").stringValue == "2 of 2" }
            guard root.events.isEmpty, window.firstResponder === editor, editor.hasMarkedText(), editor.string == draft,
                editor.markedRange() == marked, editor.selectedRange() == selection
            else { fail("composition disturbed") }
            #if AVEN_FIND_APPLE_TEMPLATES
                guard editor.selectedTextAttributes[.foregroundColor] == nil else {
                    fail("count changed selection ink")
                }
            #endif
            editor.insertText(committed, replacementRange: marked)
        }
        await root.expect("edit", committed)
        let caret = NSRange(location: committed.utf16.count, length: 0)
        guard !editor.hasMarkedText(), editor.string == committed, editor.selectedRange() == caret,
            query.stringValue == committed, window.firstResponder === editor
        else { fail("commit or caret") }
        for shift in [false, true] { await submit(shift: shift) }
        if generation == 6 {
            for shift in [false, true] { await submit(shift: shift, held: true) }
            await submit(shift: false)
        }
        try? await Task.sleep(for: .milliseconds(120))
        guard window.isKeyWindow, window.firstResponder === editor, editor.string == committed,
            !editor.hasMarkedText(), editor.selectedRange() == afterSubmit(committed, previous: caret),
            root.events.isEmpty,
            peer.window.returnDowns.isEmpty, peer.window.releases == 0,
            !peer.window.isKeyWindow, peer.events.isEmpty,
            peer.field("find.query").stringValue == "peer", peer.field("find.count").stringValue == "1 of 2"
        else { fail("settled commit or peer isolation") }
        #if AVEN_FIND_APPLE_TEMPLATES
            await root.checkEditorReuse(editor, query: query)
            guard peer.events.isEmpty, peer.field("find.query").stringValue == "peer", !peer.window.isKeyWindow else {
                fail("inactive window changed during editor reuse")
            }
        #endif
        root.close()
    }
    #if AVEN_FIND_SELECT_ALL_ON_SUBMIT
        await checkDelayedSubmit(peer: peer)
    #endif
    await checkEscape(peer: peer, marked: false)
    await checkEscape(peer: peer, marked: true)
    peer.close()
    #if AVEN_FIND_APPLE_TEMPLATES
        print("PASS template selection, marked and empty ranges, plain field editor reuse and release")
    #endif
    print("PASS queued Return and Shift+Return, scoped commits, peer isolation and remount")
}

guard CommandLine.arguments.dropFirst() == ["--guest-keyboard"] else { fail("requires --guest-keyboard in guest") }
let application = NSApplication.shared
application.setActivationPolicy(.regular)
Task { @MainActor in
    await exercise()
    exit(0)
}
application.run()
