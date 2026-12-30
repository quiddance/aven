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
    var releases = 0

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown || event.type == .keyUp else { return super.sendEvent(event) }
        dispatchingKey = true
        defer { dispatchingKey = false }
        super.sendEvent(event)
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
        guard let app = makeFind() else { fail("Find factory") }
        host = EidosHost(application: app, registry: EidosNativeRegistry())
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

    func close() {
        guard events.isEmpty, host.close() == nil else { fail("unexpected event or teardown failure") }
        window.close()
    }
}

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
    for generation in [2, 3] {
        let root = FindRoot(generation, seed: "sample")
        let window = root.window
        window.makeKeyAndOrderFront(nil)
        await waitFor("key window") { NSApp.isActive && window.isKeyWindow }
        let query = root.field("find.query")
        root.snapshot("1 of 2", focus: true)
        await waitFor("Find focus") { query.currentEditor() != nil && window.firstResponder === query.currentEditor() }
        guard let editor = query.currentEditor() as? NSTextView else { fail("Find editor unavailable") }

        for shift in [false, true] {
            let next = window.releases + 1
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard
                    let event = NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: shift ? .shift : [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil,
                        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
                else { fail("cannot construct Return") }
                NSApp.postEvent(event, atStart: false)
            }
            await waitFor("Return key up") { window.releases == next }
            await root.expect("submit", ["shift": shift, "command": false, "control": false, "alt": false])
            guard window.firstResponder === editor, editor.string == "sample" else { fail("Return changed editor") }
        }

        let (draft, committed) = generation == 2 ? ("にほん", "日本") : ("zhong", "中")
        editor.setMarkedText(
            draft, selectedRange: NSRange(location: draft.utf16.count, length: 0),
            replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let marked = editor.markedRange()
        let selection = editor.selectedRange()
        guard editor.hasMarkedText(), editor.string == draft else { fail("marked text setup") }
        root.snapshot("2 of 2")
        await waitFor("count update") { root.field("find.count").stringValue == "2 of 2" }
        guard root.events.isEmpty, window.firstResponder === editor, editor.hasMarkedText(), editor.string == draft,
            editor.markedRange() == marked, editor.selectedRange() == selection
        else { fail("composition disturbed") }
        editor.insertText(committed, replacementRange: marked)
        await root.expect("edit", committed)
        guard !editor.hasMarkedText(), editor.string == committed, !peer.window.isKeyWindow, peer.events.isEmpty,
            peer.field("find.query").stringValue == "peer", peer.field("find.count").stringValue == "1 of 2"
        else { fail("commit or peer isolation") }
        root.close()
    }
    peer.close()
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
