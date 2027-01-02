import AppKit
import EidosHost

/// Guest-only native field exercise. No global event source, browser or command execution.
@main
@MainActor
private final class CommandHost {
    private final class ProbeWindow: NSWindow {
        var presses = 0
        var releases = 0

        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown {
                precondition(isKeyWindow && NSApp.isActive && event.window === self)
                presses += 1
            }
            super.sendEvent(event)
            if event.type == .keyUp { releases += 1 }
        }
    }

    // An ordinary key-view destination makes native Tab fallthrough observable.
    private final class Destination: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }
    }

    private let window = ProbeWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 380), styleMask: [.titled], backing: .buffered, defer: false
    )
    private let destination = Destination(frame: NSRect(x: 0, y: 362, width: 100, height: 16))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-command"],
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private var keyWindow: Bool {
        NSApp.isActive && window.isVisible && window.isKeyWindow && NSApp.keyWindow === window
    }

    private func requireKey() {
        Self.requireGuest()
        guard keyWindow, destination.window === window else { exit(3) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for AppKit")
            try await Task.sleep(for: .milliseconds(10))
        }
        requireKey()
    }

    private func fields(_ view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField, field.isEditable { return [field] }
        return view.subviews.flatMap(fields)
    }

    private func buttons(_ view: NSView) -> [NSButton] {
        if let button = view as? NSButton { return [button] }
        return view.subviews.flatMap(buttons)
    }

    private func requireRow(_ host: EidosHost, _ title: String) {
        let rows = buttons(host.root)
        guard rows.count == 1, let row = rows.first, row.isEnabled,
            row.isAccessibilitySelected(), row.accessibilityLabel() == title,
            row.window === window, !row.isHiddenOrHasHiddenAncestor
        else { fatalError("Unexpected command row") }
    }

    private func editor(_ field: NSTextField) -> NSTextView {
        requireKey()
        guard let text = field.currentEditor() as? NSTextView, text === window.firstResponder,
            field.window === window, field.isEnabled, !field.isHiddenOrHasHiddenAncestor,
            text.isEditable, !text.hasMarkedText()
        else { fatalError("Lost command focus") }
        return text
    }

    private func mount(_ frame: String) async throws -> (EidosHost, NSTextField) {
        requireKey()
        precondition(pending.isEmpty && window.makeFirstResponder(destination))
        let pointer = Data("AAAAAAAA-BBBB-CCCC-DDDD-000000000001".utf8).withUnsafeBytes { session in
            aven_command_probe_create(
                EidosBytes(data: session.bindMemory(to: UInt8.self).baseAddress, len: session.count), 1)
        }
        guard let pointer else { fatalError("Missing command factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] bytes in self?.pending.append(bytes) }
        host.lifecycle(0)
        host.resize(CGSize(width: 640, height: 360))
        window.contentView?.addSubview(host.root)
        precondition(fields(host.root).isEmpty && host.updateSnapshot(Data(frame.utf8)))
        guard let field = fields(host.root).first, fields(host.root).count == 1 else {
            fatalError("Expected one field")
        }
        try await wait { field.currentEditor() != nil }
        precondition(field.accessibilityIdentifier() == "CommandBarInput")
        precondition(field.accessibilityLabel() == "Search or Enter URL")
        precondition(editor(field).string.isEmpty && pending.isEmpty)
        requireRow(host, "New Document")
        field.nextKeyView = destination
        destination.nextKeyView = field
        return (host, field)
    }

    private func edit(_ field: NSTextField) async throws {
        let input = editor(field)
        input.insertText("Docs", replacementRange: NSRange(location: 0, length: 0))
        try await expect("edit:1:1")
        precondition(editor(field) === input && input.string == "Docs")
    }

    private func expect(_ marker: String) async throws {
        try await wait { !self.pending.isEmpty }
        precondition(pending == [Data(marker.utf8)], "Unexpected command intent")
        pending.removeAll()
    }

    private func key(
        _ field: NSTextField, tab: Bool = false, shift: Bool = false
    ) async throws {
        _ = editor(field)
        let downs = window.presses
        let ups = window.releases
        let text = tab ? (shift ? "\u{19}" : "\t") : "\r"
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            requireKey()
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: shift ? .shift : [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: text, charactersIgnoringModifiers: tab ? "\t" : "\r",
                    isARepeat: false, keyCode: tab ? 48 : 36)
            else { fatalError("Local key unavailable") }
            NSApp.postEvent(event, atStart: false)
        }
        try await wait { self.window.presses > downs && self.window.releases > ups }
        precondition(window.presses == downs + 1 && window.releases == ups + 1)
    }

    private func retire(_ host: EidosHost, _ field: NSTextField) async throws {
        requireKey()
        destination.nextKeyView = nil
        precondition(pending.isEmpty && host.updateSnapshot(Data()))
        precondition(field.window == nil && fields(host.root).isEmpty && buttons(host.root).isEmpty)
        precondition(host.close() == nil)
        host.root.removeFromSuperview()
        precondition(window.makeFirstResponder(destination))
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(window.firstResponder === destination && pending.isEmpty)
    }

    private func submission() async throws {
        let (host, field) = try await mount("1")
        try await edit(field)
        let input = editor(field)
        let selection = input.selectedRange()
        precondition(buttons(host.root).isEmpty)
        try await key(field)
        precondition(pending.isEmpty && host.updateSnapshot(Data("2".utf8)))
        precondition(editor(field) === input && input.string == "Docs" && input.selectedRange() == selection)
        requireRow(host, "Docs, Search provider")
        try await key(field, shift: true)
        try await expect("submit:2:1:1000")
        precondition(editor(field) === input && input.string == "Docs")
        try await retire(host, field)
    }

    private func tabs() async throws {
        let (host, field) = try await mount("1")
        try await edit(field)
        precondition(host.updateSnapshot(Data("2T".utf8)))
        let input = editor(field)
        requireRow(host, "Docs, Search provider")
        try await key(field, tab: true)
        try await expect("tab:2:1")
        precondition(editor(field) === input && input.string == "Docs")
        try await retire(host, field)

        for shift in [false, true] {
            let (root, fresh) = try await mount(shift ? "1T" : "1")
            try await key(fresh, tab: true, shift: shift)
            if !shift { try await expect("pass:1:0") }
            precondition(pending.isEmpty && window.firstResponder === destination && fresh.currentEditor() == nil)
            try await retire(root, fresh)
        }
    }

    private func run() async throws {
        Self.requireGuest()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.autorecalculatesKeyViewLoop = false
        window.contentView?.addSubview(destination)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        try await submission()
        try await tabs()
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                try await CommandHost().run()
                print("PASS AppKit command editor, revision, modifiers, Tab, traversal and retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
