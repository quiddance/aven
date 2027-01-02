import AppKit
import AvenKit
import EidosHost

@_silgen_name("aven_find_presented_create") private func makeFind() -> OpaquePointer?

private func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL Find store: \(reason)\n".utf8))
    exit(1)
}

@MainActor
private func settle(_ ready: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !ready() {
        if ContinuousClock.now >= deadline { fail("timeout") }
        try? await Task.sleep(for: .milliseconds(10))
    }
    for _ in 0..<3 {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}

private struct Intent: Decodable {
    struct Keys: Decodable {
        let shift, command, control, alt: Bool
    }
    let generation: UInt64
    let query_revision: UInt64?
    let edit, action: String?
    let submit: Keys?
}

// One store and retained Eidos surface. Only the AVPage boundary is a recorder.
@MainActor
private final class Pilot {
    let store: AvenStore
    let host: EidosHost
    let window: NSWindow
    var generation: UInt64 = 0
    var revision: UInt64 = 0
    var owner: QuickViewTestPage?
    var pending: [Intent] = []

    init(_ store: AvenStore) {
        self.store = store
        guard let surface = makeFind(), let registry = try? FindTemplates.registry() else { fail("factory") }
        host = EidosHost(application: surface, registry: registry)
        let frame = CGRect(x: 0, y: 0, width: 360, height: 40)
        window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host.root
        host.onIntent = { [weak self] data in
            guard let self, let intent = try? JSONDecoder().decode(Intent.self, from: data) else { fail("intent") }
            pending.append(intent)
        }
        host.lifecycle(0)
        host.resize(frame.size)
    }

    func control<T: NSControl>(_ id: String) -> T {
        func locate(_ view: NSView) -> T? {
            if view.accessibilityIdentifier() == id { return view as? T }
            for child in view.subviews {
                if let found = locate(child) { return found }
            }
            return nil
        }
        guard let found = locate(host.root) else { fail("missing \(id)") }
        return found
    }

    var query: NSTextField { control("find.query") }

    func snapshot(replace: Bool = false, focus: Bool = false) {
        guard let page = store.selectedPage as? QuickViewTestPage else { fail("missing page") }
        let active = !store.findQuery.isEmpty
        let count = active ? "\(page.findActiveMatch) of \(page.findMatchCount)" : ""
        var state: [String: Any] = [
            "generation": generation, "query_revision": revision, "shown": store.findPresented,
            "select_all": focus, "count": count, "spoken_count": active ? "Match " + count : "",
            "previous": active, "next": active, "close": true,
        ]
        if replace { state["replace_query"] = store.findQuery }
        guard let data = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(data)
        else { fail("snapshot") }
        let label: NSTextField = control("find.count")
        let next: NSButton = control("find.next")
        let previous: NSButton = control("find.previous")
        guard query.isHiddenOrHasHiddenAncestor != store.findPresented,
            !store.findPresented
                || (query.stringValue == store.findQuery && next.isEnabled == active
                    && previous.isEnabled == active && label.isHiddenOrHasHiddenAncestor != active
                    && (!active || label.stringValue == count))
        else { fail("store and controls disagree") }
    }

    func open(_ page: QuickViewTestPage) {
        guard !store.findPresented, store.selectedPage === page else { fail("open target") }
        store.performCommand(.find)
        guard store.findPresented else { fail("Find command") }
        generation += 1
        revision = 1
        owner = page
        snapshot(replace: true, focus: true)
    }

    func receive() async -> String {
        await settle { !self.pending.isEmpty }
        guard pending.count == 1 else { fail("duplicate intent") }
        let event = pending.removeFirst()
        guard event.generation == generation, store.findPresented, let owner, owner === store.selectedPage
        else {
            guard event.generation + 1 == generation, event.query_revision == 5, event.action == "find.next"
            else { fail("retired payload") }
            return "retired"
        }
        if let edit = event.edit {
            guard event.query_revision == revision + 1 else { fail("edit revision") }
            revision += 1
            store.findQuery = edit
            snapshot()
            return "edit"
        }
        if event.action == "find.close" {
            guard event.query_revision == nil else { fail("close revision") }
            self.owner = nil
            store.dismissFind()
            snapshot()
            return "close"
        }
        guard event.query_revision == revision else {
            guard event.query_revision == revision - 1, event.action == "find.next" else { fail("stale payload") }
            return "stale"
        }
        let forward: Bool
        if let keys = event.submit {
            guard !keys.control, !keys.command, !keys.alt else { fail("modifiers") }
            forward = !keys.shift
        } else {
            guard event.action == "find.next" || event.action == "find.previous" else { fail("action") }
            forward = event.action == "find.next"
        }
        store.performCommand(forward ? .findNext : .findPrevious)
        snapshot()
        return forward ? "next" : "previous"
    }

    func edit(_ text: String) async {
        await settle { self.query.currentEditor() != nil }
        guard let editor = query.currentEditor() as? NSTextView else { fail("editor") }
        let all = NSRange(location: 0, length: editor.string.utf16.count)
        if text.isEmpty {
            editor.setSelectedRange(all)
            editor.deleteBackward(nil)
        } else {
            editor.insertText(text, replacementRange: all)
        }
        guard await receive() == "edit", store.findQuery == text else { fail("edit") }
    }

    func submit(shift: Bool) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: shift ? .shift : [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
            else { fail("Return") }
            NSApp.postEvent(event, atStart: false)
        }
        guard await receive() == (shift ? "previous" : "next") else { fail("submit") }
    }
}

@main
private enum MacFindStore {
    @MainActor
    static func main() {
        guard CommandLine.arguments.dropFirst() == ["--guest-store"] else { fail("requires --guest-store") }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            await exercise()
            exit(0)
        }
        app.run()
    }

    @MainActor
    static func exercise() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false) } catch {
            fail("workspace")
        }
        defer { try? FileManager.default.removeItem(at: dir) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = AvenStore(
            engine: nil, stateURL: dir.appendingPathComponent("workspace.json"),
            pasteboard: board, monitorDownloadFiles: false)
        defer { store.shutdown() }
        func tab(_ name: String) -> (UUID, QuickViewTestPage) {
            store.navigate("https://example.test/" + name)
            guard let id = store.selectedTab?.id else { fail("tab") }
            let page = QuickViewTestPage(id.uuidString)
            store.pages[id] = page
            return (id, page)
        }
        let (first, a) = tab("first")
        let (second, b) = tab("second")
        store.selectTab(first)
        let pilot = Pilot(store)
        NSApp.activate(ignoringOtherApps: true)
        pilot.window.makeKeyAndOrderFront(nil)
        await settle { pilot.window.isKeyWindow }
        pilot.open(a)
        let field = pilot.query
        let next: NSButton = pilot.control("find.next")
        let previous: NSButton = pilot.control("find.previous")
        let close: NSButton = pilot.control("find.close")
        await pilot.edit("sample")
        a.findActiveMatch = 1
        a.findMatchCount = 3
        pilot.snapshot()
        await pilot.submit(shift: false)
        await pilot.submit(shift: true)
        next.performClick(nil)
        guard await pilot.receive() == "next" else { fail("Next") }
        previous.performClick(nil)
        guard await pilot.receive() == "previous" else { fail("Previous") }
        let expected = [(true, false), (true, true), (false, true), (true, true), (false, true)]
        guard a.findRequests.count == expected.count,
            zip(a.findRequests, expected).allSatisfy({ request, flags in
                request.0 == "sample" && request.1 == flags.0 && request.2 == flags.1
            })
        else { fail("page request sequence") }
        print("PASS direct edit, Return, Shift+Return and buttons: one start, four directional requests")
        let stops = a.stoppedFind
        await pilot.edit("")
        guard a.stoppedFind == stops + 1 else { fail("clear") }
        await pilot.edit("before")
        next.performClick(nil)
        guard pilot.pending.isEmpty else { fail("synchronous click") }
        store.findQuery = "retained"
        pilot.revision += 1
        pilot.snapshot(replace: true)
        guard await pilot.receive() == "stale", a.findRequests.count == 7,
            a.findRequests.last?.0 == "retained", a.findRequests.last?.2 == false
        else { fail("query replacement") }

        let beforeSwitch = a.stoppedFind
        next.performClick(nil)
        guard pilot.pending.isEmpty else { fail("synchronous tab action") }
        store.selectTab(second)
        guard !store.findPresented, a.stoppedFind == beforeSwitch + 1 else { fail("switch") }
        pilot.owner = nil
        pilot.snapshot()
        pilot.open(b)
        guard await pilot.receive() == "retired", pilot.query === field, a.findRequests.count == 7,
            b.findRequests.count == 1, b.findRequests[0] == ("retained", true, false)
        else { fail("retained query or stale navigation") }
        print("PASS clear, stale query, tab change and retained search")
        var focused = 0
        b.onFocus = { focused += 1 }
        let beforeClose = b.stoppedFind
        close.performClick(nil)
        guard await pilot.receive() == "close", !store.findPresented, b.stoppedFind == beforeClose + 1,
            focused == 1, store.findQuery == "retained"
        else { fail("Close") }
        pilot.open(b)
        await settle { field.currentEditor() != nil }
        guard b.findRequests.count == 2, b.findRequests[1] == ("retained", true, false),
            pilot.pending.isEmpty, pilot.query === field, pilot.host.close() == nil
        else { fail("reopen or teardown") }
        pilot.window.close()
        print("PASS Close, page focus request, reopen and teardown")
    }
}
