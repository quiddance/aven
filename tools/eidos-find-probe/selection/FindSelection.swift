import AppKit
import EidosHost

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL Find selection: \(reason)\n".utf8))
    exit(1)
}

@MainActor
func checkSelection() async {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 780, height: 150), styleMask: [.titled], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    let host = EidosHost()
    var intents: [Data] = []
    host.onIntent = { intents.append($0) }
    let peer = NSTextField(frame: NSRect(x: 20, y: 20, width: 300, height: 32))
    peer.setAccessibilityIdentifier("probe.peer")
    guard let parent = window.contentView else { fail("window missing content view") }
    parent.addSubview(peer)
    parent.addSubview(host.root)
    host.root.setFrameOrigin(NSPoint(x: 0, y: 70))
    host.lifecycle(0)
    host.resize(CGSize(width: 780, height: 64))
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)

    func waitFor(_ reason: String, _ ready: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !ready() {
            if ContinuousClock.now >= deadline {
                fail(
                    "\(reason) active=\(NSApp.isActive) key=\(window.isKeyWindow) responder=\(window.firstResponder?.className ?? "none")"
                )
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // Allow queued layout, focus and intent delivery to run before negative assertions.
    func drain() async {
        for _ in 0..<3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        guard NSApp.isActive && window.isKeyWindow else { fail("lost the guest key window") }
    }

    func field(_ id: String, in view: NSView) -> NSTextField? {
        if view.accessibilityIdentifier() == id { return view as? NSTextField }
        for child in view.subviews {
            if let found = field(id, in: child) { return found }
        }
        return nil
    }

    let sample = "A🔎日本語"
    func snapshot(shown: Bool = true, select: Bool = false, seed: Bool = false, count: String = "1 of 2") {
        var state: [String: Any] = [
            "shown": shown, "select_all": select, "count": count, "previous": false, "next": true, "close": true,
        ]
        if seed { state["replace_query"] = sample }
        guard let bytes = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(bytes) else {
            fail("rejected snapshot shown=\(shown) select=\(select)")
        }
    }

    await waitFor("activation") { NSApp.isActive && window.isKeyWindow }
    snapshot(shown: false, seed: true)
    guard let query = field("find.query", in: host.root), let count = field("find.count", in: host.root),
        query.isHiddenOrHasHiddenAncestor
    else { fail("hidden Find controls missing or exposed") }

    // AppKit can flatten ignored containers and return non-view accessibility elements.
    func verifyAX(_ phase: String, visible: Bool) {
        var seen = Set<ObjectIdentifier>()
        var trace: [String] = []
        var queryNodes: [String] = []
        var peerNodes: [String] = []
        func identifier(_ id: String?) -> String {
            guard let id, !id.isEmpty else { return "none" }
            return id.hasPrefix("find.") || id == "probe.peer" ? id : "other"
        }
        func visit(_ node: AnyObject) {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return }
            let element = node as? NSAccessibilityProtocol
            let id = identifier(element?.accessibilityIdentifier())
            let descriptor = "\(type(of: node))/\(id)"
            if trace.count < 24 {
                trace.append("\(element?.accessibilityRole()?.rawValue ?? "-")/\(descriptor)")
            }
            if node === peer || node === peer.cell { peerNodes.append(descriptor) }
            if node === query || node === query.cell { queryNodes.append(descriptor) }
            for child in NSAccessibility.unignoredChildren(from: element?.accessibilityChildren() ?? []) {
                visit(child as AnyObject)
            }
        }
        visit(window)
        let summary = "AX \(phase) query=\(queryNodes.count) peer=\(peerNodes.count)"
        let fields = "queryNodes=\(queryNodes) queryControl=\(identifier(query.accessibilityIdentifier()))"
        let peers = "peerNodes=\(peerNodes) peerControl=\(identifier(peer.accessibilityIdentifier()))"
        FileHandle.standardError.write(Data("\(summary) \(fields) \(peers)\n".utf8))
        guard peerNodes.count == 1, queryNodes.count == (visible ? 1 : 0) else {
            fail("\(summary) nodes=\(seen.count) \(trace.joined(separator: " "))")
        }
    }

    func ownsFocus(_ field: NSTextField) -> Bool {
        guard let editor = field.currentEditor() else { return false }
        return window.firstResponder === editor
    }

    func selected() -> Bool {
        guard ownsFocus(query), let editor = query.currentEditor() as? NSTextView else { return false }
        return editor.string == sample && editor.selectedRange() == NSRange(location: 0, length: sample.utf16.count)
    }

    snapshot(select: true)
    await waitFor("initial Unicode selection") { selected() }
    guard let editor = query.currentEditor() as? NSTextView else { fail("missing Find editor") }
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    guard !selected() else { fail("could not collapse selection") }
    snapshot(select: true)
    await waitFor("repeat selection") { selected() && query.currentEditor() === editor }

    await drain()
    verifyAX("active", visible: true)
    snapshot(shown: false)
    await drain()
    verifyAX("hidden", visible: false)
    guard query.isHiddenOrHasHiddenAncestor, !ownsFocus(query) else { fail("hidden Find retained focus or visibility") }
    guard window.makeFirstResponder(peer), ownsFocus(peer) else { fail("peer refused focus") }
    snapshot()
    await drain()
    verifyAX("revealed", visible: true)
    guard !query.isHiddenOrHasHiddenAncestor, query.stringValue == sample,
        field("find.query", in: host.root) === query,
        field("find.count", in: host.root) === count, ownsFocus(peer)
    else { fail("reveal lost identity, text or peer focus") }

    snapshot(select: true)
    snapshot(shown: false)
    snapshot()
    await drain()
    guard ownsFocus(peer) else { fail("stale request stole focus after reveal") }

    // Exercise AppKit's text input client directly, without invoking a system input method.
    func markedCheck(_ target: NSTextField, name: String, result: String) async {
        guard ownsFocus(target), let text = target.currentEditor() as? NSTextView else {
            fail("\(name) editor missing")
        }
        text.setMarkedText(
            "に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
        let marked = text.markedRange()
        let selection = text.selectedRange()
        let draft = text.string
        guard text.hasMarkedText(), marked.length > 0 else { fail("\(name) marked text setup") }
        snapshot(select: true, count: result)
        await drain()
        guard ownsFocus(target), text.hasMarkedText(), text.markedRange() == marked, text.string == draft,
            text.selectedRange() == selection, count.stringValue == result, intents.isEmpty
        else {
            fail("\(name) composition disturbed or emitted premature intent")
        }
        text.unmarkText()
        await drain()
        guard ownsFocus(target), !text.hasMarkedText(), text.selectedRange() == selection else {
            fail("\(name) delayed selection after unmark")
        }
    }

    await markedCheck(peer, name: "peer", result: "2 of 2")
    snapshot(select: true)
    await waitFor("fresh request after peer composition") { selected() }
    await markedCheck(query, name: "Find", result: "1 of 2")
    guard window.makeFirstResponder(peer), ownsFocus(peer) else { fail("peer refocus") }
    snapshot(select: true)
    guard host.close() == nil else { fail("host close") }
    await drain()
    guard ownsFocus(peer) else { fail("closed root took focus") }
    window.close()
    print("PASS Find Unicode reselection, retained controls, stale focus and AppKit marked text")
}

guard CommandLine.arguments.dropFirst() == ["--guest-selection"] else {
    fail("requires --guest-selection in hidden guest")
}
let application = NSApplication.shared
application.setActivationPolicy(.regular)
Task { @MainActor in
    await checkSelection()
    exit(0)
}
application.run()
