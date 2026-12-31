import AppKit
import EidosHost

/// A synthetic page has no services or browser identity.
private final class Page: NSView {
    override var acceptsFirstResponder: Bool { true }
    private(set) var clicks = 0
    override func mouseDown(with event: NSEvent) { clicks += 1 }
    override func mouseUp(with event: NSEvent) {}
}

private final class Slot: NSView {
    override var intrinsicContentSize: NSSize { .zero }
    private(set) var page: Page?
    private(set) var key: UInt64 = 0
    private(set) var disposed = false

    func update(_ data: Data) {
        precondition(!disposed && data.count == 8)
        let next = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        guard key != next else { return }
        detach()
        key = next
        guard next != 0 else { return }
        let child = Page(frame: bounds)
        child.autoresizingMask = [.width, .height]
        child.setAccessibilityElement(true)
        child.setAccessibilityRole(.group)
        child.setAccessibilityLabel("Synthetic page")
        addSubview(child)
        page = child
    }

    private func detach() {
        if let page, let window, window.firstResponder === page {
            precondition(window.makeFirstResponder(nil))
        }
        page?.removeFromSuperview()
        page = nil
        key = 0
    }

    func dispose() {
        precondition(!disposed)
        disposed = true
        detach()
    }

    func focus() -> Bool {
        guard !disposed, !isHiddenOrHasHiddenAncestor, let page, let window, window.isKeyWindow else { return false }
        return window.makeFirstResponder(page) && window.firstResponder === page
    }
}

private struct Fixtures {
    typealias Object = [String: Any]
    let owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000"
    let frames: [Object]
    let toolbar: [Object]

    init() throws {
        func read(_ path: String) throws -> [Object] {
            try String(contentsOfFile: path, encoding: .utf8).split(whereSeparator: \.isNewline).map {
                guard let row = try JSONSerialization.jsonObject(with: Data($0.utf8)) as? Object else {
                    fatalError("Invalid fixture")
                }
                return row
            }
        }
        frames = try read(CommandLine.arguments[2])
        toolbar = try read(CommandLine.arguments[3])
        precondition(frames.count == 3 && toolbar.count == 6)
    }

    func snapshot(_ revision: Int, page: Int, shown: Bool = true, includeFind: Bool = true, keepEditor: Bool = false)
        throws -> Data
    {
        var frame = frames[revision == 2 ? 1 : 0]
        var bar = toolbar[shown ? revision - 1 : 5]
        guard var content = frame["content"] as? Object, var address = bar["address"] as? Object,
            var find = content["find"] as? Object, var state = find["state"] as? Object
        else { fatalError("Missing fixture groups") }
        frame["revision"] = revision
        bar["page"] = page
        bar["revision"] = revision
        bar["window"] = owner
        address["window"] = owner
        bar["address"] = address
        if var navigation = bar["navigation"] as? Object {
            navigation["window"] = owner
            bar["navigation"] = navigation
        }
        content["toolbar"] = bar
        if revision == 2 && !keepEditor { content["focus_page"] = 1 }
        if revision >= 2 { content.removeValue(forKey: "commands") }
        state["generation"] = page
        find["state"] = state
        find["document"] = page
        content["find"] = shown && includeFind && (revision != 2 || keepEditor) ? find : nil
        frame["content"] = content
        return try JSONSerialization.data(withJSONObject: frame)
    }

    func commandFrame(_ revision: Int) throws -> Data {
        let base = try snapshot(revision, page: 1, includeFind: false, keepEditor: true)
        guard var frame = try JSONSerialization.jsonObject(with: base) as? Object,
            var content = frame["content"] as? Object,
            let original = frames[revision == 2 ? 1 : 0]["content"] as? Object,
            var commands = original["commands"] as? Object, var state = commands["state"] as? Object
        else { fatalError("Invalid command fixture") }
        commands["generation"] = revision == 2 ? 1 : 0
        if revision == 4 {
            commands["opening"] = 4
            let fresh = "AAAAAAAA-BBBB-CCCC-DDDD-000000000082"
            commands["session"] = fresh
            state["session"] = fresh
            commands["state"] = state
        }
        if revision == 3 {
            content.removeValue(forKey: "commands")
            content["focus_page"] = 1
        } else {
            content["commands"] = commands
        }
        frame["content"] = content
        return try JSONSerialization.data(withJSONObject: frame)
    }

    func clear() throws -> Data {
        var frame = frames[2]
        frame["revision"] = 6
        return try JSONSerialization.data(withJSONObject: frame)
    }
}

@main
@MainActor
private final class PageSlotHost {
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered,
        defer: false
    )
    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--guest-page",
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private var keyWindow: Bool {
        NSApp.isActive && window.isVisible && window.isKeyWindow && NSApp.keyWindow === window
    }

    private func requireKey() {
        Self.requireGuest()
        guard keyWindow else { exit(3) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for AppKit")
            try await Task.sleep(for: .milliseconds(10))
        }
        requireKey()
    }

    private let slot = Slot(frame: .zero)
    private var mounted = false
    private var requests = 0

    private enum Scenario { case standard, cancellation, modal, editor }

    private func mount(_ owner: String, scenario: Scenario) -> EidosHost {
        let registry = EidosNativeRegistry()
        registry.register("space.aven.page", version: 1) { [self] label, initial, _, _ in
            precondition(label.isEmpty && !mounted)
            mounted = true
            slot.clipsToBounds = true
            slot.setAccessibilityElement(false)
            slot.update(initial)
            return EidosNativeComponent(
                view: slot, update: slot.update, measure: { _ in .zero },
                requestFocus: { [weak self] in
                    guard let self else { return false }
                    self.requests += 1
                    return self.slot.focus()
                }, dispose: slot.dispose)
        }
        let pointer = Data(owner.utf8).withUnsafeBytes { bytes in
            let id = EidosBytes(data: bytes.bindMemory(to: UInt8.self).baseAddress, len: bytes.count)
            switch scenario {
            case .editor: return aven_command_editor_probe_create(id, 1)
            case .modal: return aven_command_overlay_probe_create(id, 1)
            case .standard, .cancellation: return aven_page_slot_probe_create(id, 1)
            }
        }
        guard let pointer else { fatalError("Missing page factory") }
        let host = EidosHost(application: pointer, registry: registry)
        host.onIntent = { _ in fatalError("Unexpected action") }
        host.lifecycle(0)
        window.contentView?.addSubview(host.root)
        host.resize(CGSize(width: 1200, height: 800))
        return host
    }

    private func controls(_ view: NSView) -> [NSControl] {
        view.subviews.flatMap { child -> [NSControl] in
            if let control = child as? NSControl { return [control] }
            return controls(child)
        }
    }

    private func hit(_ point: CGPoint, in root: NSView) -> NSView? {
        guard let content = window.contentView, let parent = content.superview else { fatalError("Missing window") }
        return content.hitTest(root.convert(point, to: parent))
    }

    private func clickPage(_ child: Page, at point: CGPoint, in root: NSView) {
        requireKey()
        precondition(hit(point, in: root) === child, "Uncovered page intercepted")
        let before = child.clicks
        click(point, in: root)
        precondition(child.clicks == before + 1)
    }

    private func click(_ point: CGPoint, in root: NSView) {
        requireKey()
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: kind, location: root.convert(point, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { fatalError("Missing local click") }
            window.sendEvent(event)
        }
    }

    private func center(_ view: NSView, in root: NSView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: root)
    }

    private func overlay(_ control: NSControl, page: CGRect, root: NSView) -> CGRect {
        let bounds = control.convert(control.bounds, to: root)
        precondition(
            control.isEnabled && !control.isHiddenOrHasHiddenAncestor && !bounds.isEmpty && page.contains(bounds))
        let target = hit(center(control, in: root), in: root)
        precondition(target === control || target?.isDescendant(of: control) == true, "Overlay missed its target")
        return bounds
    }

    private func measure(_ host: EidosHost, key: UInt64, blocked: Bool = false) -> (Page, CGRect) {
        requireKey()
        let root = host.root
        root.layoutSubtreeIfNeeded()
        guard slot.window === window, slot.key == key, let child = slot.page, slot.subviews == [child],
            child.isAccessibilityElement(), !slot.isAccessibilityElement(),
            child.accessibilityLabel() == "Synthetic page",
            !child.isHiddenOrHasHiddenAncestor, child.frame == slot.bounds, slot.clipsToBounds
        else { fatalError("Invalid page child") }
        let accessible = NSAccessibility.unignoredChildren(from: slot.subviews)
        precondition(accessible.count == 1 && (accessible.first as? Page) === child)
        let rect = slot.convert(slot.bounds, to: root)
        let items = controls(root)
        guard let address = items.first(where: { $0.accessibilityLabel() == "Address bar" }),
            let tab = items.first(where: { $0.accessibilityLabel() == "Regular, Active" })
        else { fatalError("Missing chrome") }
        print("Page \(key) in \(root.bounds.size) at \(rect)")
        fflush(stdout)
        precondition(
            root.isFlipped && !rect.isEmpty && root.bounds.contains(rect) && slot.visibleRect.contains(slot.bounds))
        precondition(address.convert(address.bounds, to: root).maxY <= rect.minY)
        precondition(tab.convert(tab.bounds, to: root).maxX <= rect.minX)
        for control in [address, tab] {
            var branch: NSView = control
            while let parent = branch.superview, !slot.isDescendant(of: parent) { branch = parent }
            precondition(branch.convert(branch.bounds, to: root).intersection(rect).isEmpty)
        }
        for item in items where !item.isHiddenOrHasHiddenAncestor {
            let bounds = item.convert(item.bounds, to: root)
            precondition(bounds.intersection(rect).isEmpty || rect.contains(bounds), "Control straddles page edge")
        }
        for x in [rect.minX + 16, rect.maxX - 16] where !blocked {
            precondition(hit(CGPoint(x: x, y: rect.maxY - 16), in: root) === child, "Page intercepted")
        }
        return (child, rect)
    }

    private func check(_ host: EidosHost, key: UInt64) -> (Page, NSTextField, CGRect) {
        let (child, rect) = measure(host, key: key)
        guard
            let field = controls(host.root).first(where: { $0.accessibilityIdentifier() == "find.query" })
                as? NSTextField
        else { fatalError("Missing Find field") }
        let items = controls(host.root)
        guard let next = items.first(where: { $0.accessibilityIdentifier() == "find.next" }) else {
            fatalError("Missing Find Next")
        }
        let query = overlay(field, page: rect, root: host.root)
        verifyWidth(query)
        precondition(
            hit(CGPoint(x: rect.minX + 16, y: query.midY), in: host.root) === child, "Find intercepted top page")
        let arrow = overlay(next, page: rect, root: host.root)
        precondition(query.minX > rect.midX && query.maxY < rect.midY && arrow.minX >= query.maxX)
        if key == 1 {
            guard let result = items.first(where: { $0.accessibilityLabel() == "New Document" }) else {
                fatalError("Missing command")
            }
            let row = overlay(result, page: rect, root: host.root)
            precondition(row.minX <= rect.midX && row.maxX >= rect.midX && row.minY > query.maxY)
            print("Find \(query), command \(row)")
            fflush(stdout)
        }
        return (child, field, rect)
    }

    private func run(_ scenario: Scenario) async throws {
        Self.requireGuest()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        let fixtures = try Fixtures()
        let host = mount(fixtures.owner, scenario: scenario)
        switch scenario {
        case .standard: try await exercise(host, fixtures)
        case .cancellation: try await verifyCancellation(host, fixtures)
        case .modal: try await verifyModal(host, fixtures)
        case .editor: try await verifyEditor(host, fixtures)
        }
    }

    private func verifyWidth(_ query: CGRect) {
        print("Query width in points", query.width)
        fflush(stdout)
        precondition(query.width >= 100, "Collapsed Find query")
    }

    private func verifyModal(_ host: EidosHost, _ fixtures: Fixtures) async throws {
        let event: [String: Any] = [
            "kind": "dismiss", "payload": "1|AAAAAAAA-BBBB-CCCC-DDDD-000000000081|1|1",
            "revision": 1, "window": fixtures.owner, "version": 1,
            "space": "AAAAAAAA-BBBB-CCCC-DDDD-000000000001",
        ]
        let expected = try JSONSerialization.data(withJSONObject: event, options: .sortedKeys)
        var received = 0
        host.onIntent = { bytes in
            precondition(received == 0 && bytes == expected, "Unexpected modal event")
            received += 1
        }
        let first = try fixtures.snapshot(1, page: 1)
        precondition(host.updateSnapshot(first))
        try await Task.sleep(for: .milliseconds(100))
        let root = host.root
        let (child, page) = measure(host, key: 1, blocked: true)
        let items = controls(root)
        guard let field = items.first(where: { $0.accessibilityIdentifier() == "find.query" }) as? NSTextField,
            let result = items.first(where: { $0.accessibilityLabel() == "New Document" })
        else { fatalError("Missing modal controls") }
        let row = overlay(result, page: page, root: root)
        verifyWidth(field.convert(field.bounds, to: root))
        let query = center(field, in: root)
        let exposed = CGPoint(x: page.minX + 16, y: page.maxY - 16)
        precondition(page.contains(query) && !row.contains(query) && !row.contains(exposed))
        guard let shield = hit(exposed, in: root), shield !== child, hit(query, in: root) === shield else {
            fatalError("Backdrop failed to cover both targets")
        }
        precondition(received == 0 && window.makeFirstResponder(nil) && field.currentEditor() == nil)
        click(exposed, in: root)
        try await wait { received == 1 }
        click(query, in: root)
        try await Task.sleep(for: .milliseconds(100))
        precondition(child.clicks == 0 && field.currentEditor() == nil && received == 1)
        let closed = try fixtures.snapshot(2, page: 1, keepEditor: true)
        precondition(host.updateSnapshot(closed))
        let (retained, bare) = measure(host, key: 1)
        precondition(retained === child && bare == page && result.window == nil)
        let restored = overlay(field, page: page, root: root)
        verifyWidth(restored)
        clickPage(child, at: CGPoint(x: page.minX + 16, y: restored.midY), in: root)
        precondition(restored.contains(query))
        clickPage(child, at: exposed, in: root)
        precondition(window.makeFirstResponder(field) && field.currentEditor() === window.firstResponder)
        let clear = try fixtures.clear()
        precondition(host.updateSnapshot(clear) && child.window == nil && field.window == nil)
        precondition(host.close() == nil && slot.disposed && received == 1 && !host.updateSnapshot(first))
        print("PASS modal dismissal and restored hit targets")
    }

    private func verifyCancellation(_ host: EidosHost, _ fixtures: Fixtures) async throws {
        let first = try fixtures.snapshot(1, page: 1)
        let request = try fixtures.snapshot(2, page: 1)
        // No replacement editor or other focus request may mask delivery of the old one.
        let replace = try fixtures.snapshot(3, page: 2, includeFind: false)
        precondition(host.updateSnapshot(first))
        try await Task.sleep(for: .milliseconds(100))
        let (original, field, initial) = check(host, key: 1)
        precondition(window.makeFirstResponder(field) && field.currentEditor() === window.firstResponder)
        precondition(host.updateSnapshot(request) && requests == 0 && slot.page === original)
        precondition(host.updateSnapshot(replace) && requests == 0)
        let (replacement, bare) = measure(host, key: 2)
        precondition(bare == initial)
        precondition(original !== replacement && original.window == nil && field.window == nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(requests == 0 && slot.page === replacement && window.firstResponder !== replacement)
        precondition(host.close() == nil && slot.disposed && replacement.window == nil)
        precondition(!slot.focus() && !host.updateSnapshot(request))
        print("PASS queued focus cancelled before page replacement delivery")
    }

    private func exercise(_ host: EidosHost, _ fixtures: Fixtures) async throws {
        precondition(mounted && slot.key == 0 && slot.isHidden && slot.subviews.isEmpty)
        let first = try fixtures.snapshot(1, page: 1)
        precondition(host.updateSnapshot(first))
        try await Task.sleep(for: .milliseconds(100))
        let (original, field, initial) = check(host, key: 1)
        precondition(requests == 0 && window.firstResponder !== original)
        clickPage(original, at: CGPoint(x: initial.minX + 16, y: initial.maxY - 16), in: host.root)
        precondition(window.makeFirstResponder(original) && window.firstResponder === original)
        let size = CGSize(width: 1300, height: 850)
        window.setContentSize(size)
        host.resize(size)
        let (resized, _, larger) = check(host, key: 1)
        precondition(
            original === resized && larger.width == initial.width + 100 && larger.height == initial.height + 50)
        func send(_ revision: Int, _ page: Int, shown: Bool = true) throws {
            requireKey()
            let frame = try fixtures.snapshot(revision, page: page, shown: shown)
            precondition(host.updateSnapshot(frame), "Rejected page revision \(revision)")
        }
        guard let result = controls(host.root).first(where: { $0.accessibilityLabel() == "New Document" }),
            window.makeFirstResponder(field), let editor = field.currentEditor(), editor === window.firstResponder
        else { fatalError("Missing command or focused Find editor") }
        let oldTargets = [center(field, in: host.root), center(result, in: host.root)]
        try send(2, 1)
        // NativeFocus delivers the request on the next main-queue turn.
        try await wait { self.requests > 0 }
        let (retained, bare) = measure(host, key: 1)
        precondition(bare == larger && retained === original)
        precondition(field.window == nil && field.currentEditor() == nil && result.window == nil)
        precondition(requests == 1 && window.firstResponder === original)
        for point in oldTargets { clickPage(retained, at: point, in: host.root) }
        try send(3, 2)
        let (replacement, next, withFind) = check(host, key: 2)
        precondition(withFind == larger)
        precondition(replacement !== original && field !== next && original.window == nil && field.window == nil)
        precondition(window.firstResponder !== original && slot.focus())
        try send(4, 3, shown: false)
        precondition(slot.key == 0 && slot.isHidden && slot.subviews.isEmpty && !slot.focus())
        precondition(replacement.window == nil && window.firstResponder !== replacement && next.window == nil)
        try send(5, 4)
        let (last, _, restored) = check(host, key: 4)
        precondition(restored == larger)
        precondition(slot.focus() && !host.updateSnapshot(first) && slot.page === last)
        let clear = try fixtures.clear()
        precondition(host.updateSnapshot(clear) && slot.isHidden && slot.subviews.isEmpty && last.window == nil)
        precondition(window.firstResponder !== last && !slot.focus())
        precondition(host.close() == nil && slot.disposed && slot.window == nil)
        precondition(requests == 1 && !slot.focus() && !host.updateSnapshot(first))
        requireKey()
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                try await PageSlotHost().run(.standard)
                try await PageSlotHost().run(.cancellation)
                try await PageSlotHost().run(.modal)
                try await PageSlotHost().run(.editor)
                print("PASS AppKit page slot, layout, focus, replacement and retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}

extension PageSlotHost {
    private func commandField(_ root: NSView) -> NSTextField {
        let fields = controls(root).filter { $0.accessibilityIdentifier() == "CommandBarInput" }
        guard fields.count == 1, let field = fields.first as? NSTextField,
            field.accessibilityLabel() == "Command query", field.window === window,
            field.isEnabled, !field.isHiddenOrHasHiddenAncestor
        else { fatalError("Missing unique command field") }
        return field
    }

    private func commandEditor(_ field: NSTextField) -> NSTextView {
        requireKey()
        guard let editor = field.currentEditor() as? NSTextView, editor === window.firstResponder,
            editor.isEditable, !editor.hasMarkedText()
        else { fatalError("Command lost focus") }
        return editor
    }

    private func verifyEditor(_ host: EidosHost, _ fixtures: Fixtures) async throws {
        let root = host.root
        let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000081"
        var events: [Data] = []
        host.onIntent = { events.append($0) }
        func receive(_ revision: Int, _ kind: String, _ payload: String) async throws {
            let expected: [String: Any] = [
                "kind": kind, "payload": payload, "revision": revision, "window": fixtures.owner,
                "version": 1, "space": "AAAAAAAA-BBBB-CCCC-DDDD-000000000001",
            ]
            let bytes = try JSONSerialization.data(withJSONObject: expected, options: .sortedKeys)
            try await wait { !events.isEmpty }
            precondition(events == [bytes], "Unexpected command route")
            events.removeAll()
        }
        func send(_ revision: Int) throws {
            requireKey()
            let frame = try fixtures.commandFrame(revision)
            precondition(host.updateSnapshot(frame))
        }
        func result() -> NSButton? {
            controls(root).first(where: { $0.accessibilityLabel() == "New Document" }) as? NSButton
        }
        func requireResult(_ page: CGRect) {
            guard let row = result(),
                row.isAccessibilitySelected()
            else { fatalError("Missing selected command result") }
            _ = overlay(row, page: page, root: root)
        }
        try send(1)
        let field = commandField(root)
        try await wait { field.currentEditor() != nil }
        let editor = commandEditor(field)
        let (child, page) = measure(host, key: 1, blocked: true)
        precondition(editor.string == "initial" && events.isEmpty)
        requireResult(page)
        editor.insertText("local", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await receive(1, "editor", "1|\(session)|1|1|1|edit")
        precondition(result() == nil && commandEditor(field) === editor && editor.string == "local")
        let selection = NSRange(location: 1, length: 3)
        editor.setSelectedRange(selection)
        precondition(editor.selectedRange() == selection)
        try send(2)
        let (same, refreshed) = measure(host, key: 1, blocked: true)
        precondition(child === same && refreshed == page && commandField(root) === field)
        precondition(commandEditor(field) === editor && editor.string == "local" && editor.selectedRange() == selection)
        requireResult(page)
        editor.insertText("2", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        try await receive(2, "editor", "1|\(session)|1|2|2|edit")
        precondition(result() == nil && commandEditor(field) === editor && editor.string == "local2")
        let outside = CGPoint(x: page.minX + 16, y: page.maxY - 16)
        guard let target = hit(outside, in: root), target !== child else { fatalError("Missing command shield") }
        click(outside, in: root)
        try await receive(2, "dismiss", "2|\(session)|1|2|2")
        precondition(child.clicks == 0 && requests == 0)
        try send(3)
        try await wait { self.requests == 1 }
        let (retained, bare) = measure(host, key: 1)
        precondition(child === retained && bare == page && window.firstResponder === child)
        precondition(field.window == nil && field.currentEditor() == nil && child.clicks == 0)
        clickPage(child, at: outside, in: root)
        try send(4)
        let fresh = commandField(root)
        try await wait { fresh.currentEditor() != nil }
        precondition(fresh !== field && commandEditor(fresh).string == "initial")
        precondition(slot.page === child && child.clicks == 1)
        requireResult(page)
        let clear = try fixtures.clear()
        precondition(host.updateSnapshot(clear) && fresh.window == nil && child.window == nil)
        precondition(host.close() == nil && slot.disposed && requests == 1 && events.isEmpty)
        print("PASS AppKit command editor, pending dismissal, restoration and reopening")
    }
}
