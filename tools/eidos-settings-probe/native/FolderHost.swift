import AppKit
import CoreText
import EidosHost

/// Guest-only synthetic folder. Exercises the field editor without system-wide events.
@main
@MainActor
private final class FolderHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 240, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 240, height: 300))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-folder"],
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private var keyWindow: Bool {
        NSApp.isActive && window.isVisible && window.isKeyWindow && NSApp.keyWindow === window
    }

    private func requireKey() {
        Self.requireGuest()
        guard keyWindow, pane.window === window else { exit(3) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for AppKit")
            try await Task.sleep(for: .milliseconds(10))
        }
        requireKey()
    }

    private func expect(_ marker: String) async throws {
        try await wait { !self.pending.isEmpty }
        precondition(pending == [Data(marker.utf8)], "Unexpected folder event")
        pending.removeAll()
    }

    private func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child -> [T] in
            if let control = child as? T { return [control] }
            return controls(child, type)
        }
    }

    private func field() -> NSTextField {
        let fields = controls(pane, NSTextField.self).filter(\.isEditable)
        guard fields.count == 1, let query = fields.first,
            query.accessibilityLabel() == "Search Work", query.window === window,
            query.isEnabled, !query.isHiddenOrHasHiddenAncestor, !query.visibleRect.isEmpty
        else { fatalError("Missing Folder field") }
        return query
    }

    private func editor(_ query: NSTextField) -> NSTextView {
        requireKey()
        guard field() === query, let input = query.currentEditor() as? NSTextView,
            input === window.firstResponder, input.isEditable, !input.hasMarkedText()
        else { fatalError("Lost Folder editor") }
        return input
    }

    private func buttons() -> [NSButton] { controls(pane, NSButton.self) }

    private func visible(_ view: NSView) -> Bool {
        view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
    }

    private func rows() -> [NSButton] {
        requireKey()
        let rows = buttons().sorted { a, b in
            let y = a.convert(a.bounds, to: pane).midY
            let other = b.convert(b.bounds, to: pane).midY
            return pane.isFlipped ? y < other : y > other
        }
        precondition(rows.count == 2)
        for (index, row) in rows.enumerated() {
            let labels = ["Notes", index == 0 ? "First" : "Second"]
            let text = controls(row, NSTextField.self)
            precondition(visible(row) && row.isEnabled && row.isAccessibilitySelected() == (index == 0))
            precondition(row.accessibilityLabel() == labels.joined(separator: ", "))
            precondition(text.map(\.stringValue) == labels && text.allSatisfy(visible))
        }
        return rows
    }

    // Retain the original target and selector as well as the button so a detached
    // control losing its target alone cannot account for the stale rejection.
    private func queued(_ button: NSButton) -> () -> Void {
        guard let target = button.target, let action = button.action else { fatalError("Missing row target") }
        return {
            self.requireKey()
            precondition(button.window == nil && button.target == nil && button.action == nil)
            button.performClick(nil)
            precondition(NSApp.sendAction(action, to: target, from: button))
            precondition(self.pending.isEmpty)
        }
    }

    private func send(_ step: String, to host: EidosHost) {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)), "Rejected Folder step")
        pane.layoutSubtreeIfNeeded()
    }

    private func exercise(_ host: EidosHost) async throws {
        send("initial", to: host)
        let original = rows()
        let stale = original.map(queued)
        let query = field()
        try await wait { query.currentEditor() != nil }
        let input = editor(query)
        precondition(input.string.isEmpty, "Unexpected initial query")
        let placeholder = query.placeholderAttributedString?.string ?? query.placeholderString
        precondition(placeholder == "Search Work…", "Unexpected Folder placeholder")
        input.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        try await expect("edit:1")
        precondition(buttons().isEmpty)
        for invoke in stale { invoke() }

        send("empty", to: host)
        let message = controls(pane, NSTextField.self).filter { $0.stringValue == "No matching tabs" }
        precondition(buttons().isEmpty && message.count == 1 && visible(message[0]))
        precondition(editor(query) === input && input.string == "x")
        input.deleteBackward(nil)
        try await expect("edit:2")
        send("reset", to: host)
        precondition(editor(query) === input && input.string.isEmpty && message[0].window == nil)
        let fresh = rows()
        let replay = fresh.map(queued)
        for invoke in stale { invoke() }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        let current = rows()
        precondition(pending.isEmpty && current[0] === fresh[0] && current[1] === fresh[1])
        precondition(editor(query) === input && input.string.isEmpty)
        fresh[1].performClick(nil)
        try await expect("open:1")
        precondition(query.window == nil && query.currentEditor() == nil)
        precondition(controls(pane, NSTextField.self).isEmpty && buttons().isEmpty)
        for invoke in replay { invoke() }
        send("close", to: host)
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(host.close() == nil && !host.updateSnapshot(Data("initial".utf8)) && pending.isEmpty)
    }

    private func run() async throws {
        Self.requireGuest()
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let icons = folder.appendingPathComponent("AvenIcons.ttf")
        precondition(CTFontManagerRegisterFontsForURL(icons as CFURL, .process, nil), "Missing AvenIcons.ttf")
        defer { CTFontManagerUnregisterFontsForURL(icons as CFURL, .process, nil) }
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = pane
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        precondition(window.makeFirstResponder(pane) && window.firstResponder === pane)
        guard let pointer = aven_folder_probe_create(1) else { fatalError("Missing Folder factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] marker in self?.pending.append(marker) }
        host.lifecycle(0)
        pane.addSubview(host.root)
        host.resize(pane.bounds.size)
        try await exercise(host)
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                try await FolderHost().run()
                print("PASS AppKit Folder Preview")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
