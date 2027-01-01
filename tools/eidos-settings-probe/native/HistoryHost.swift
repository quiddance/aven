import AppKit
import EidosHost

/// Synthetic inputs only. The factory emits generation markers with no history service.
@main
@MainActor
private final class HistoryHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 660, height: 520), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 660, height: 520))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-history"],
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
        precondition(pending == [Data(marker.utf8)], "Unexpected history event")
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
            query.accessibilityLabel() == "Search history", query.window === window,
            query.isEnabled, !query.isHiddenOrHasHiddenAncestor, !query.visibleRect.isEmpty
        else { fatalError("Missing History field") }
        return query
    }

    private func editor(_ query: NSTextField) -> NSTextView {
        requireKey()
        guard field() === query, let input = query.currentEditor() as? NSTextView,
            input === window.firstResponder, input.isEditable, !input.hasMarkedText()
        else { fatalError("Lost History editor") }
        return input
    }

    private func buttons() -> [NSButton] { controls(pane, NSButton.self) }

    private let visit = "Visit, https://visits.invalid/, Today"

    private func button(_ label: String) -> NSButton {
        let matches = buttons().filter { $0.accessibilityLabel() == label }
        guard matches.count == 1, let button = matches.first, button.isEnabled,
            !button.isHiddenOrHasHiddenAncestor, !button.visibleRect.isEmpty
        else { fatalError("Missing History button") }
        return button
    }

    private func requireLabel(_ text: String) {
        let labels = controls(pane, NSTextField.self).filter { !$0.isEditable && $0.stringValue == text }
        precondition(labels.count == 1 && !labels[0].isHiddenOrHasHiddenAncestor && !labels[0].visibleRect.isEmpty)
    }

    private func stale(_ row: NSButton) {
        requireKey()
        precondition(row.window == nil && row.target == nil && row.action == nil)
        row.performClick(nil)
        precondition(pending.isEmpty)
    }

    private func send(_ step: String, to host: EidosHost) {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)), "Rejected History step")
        pane.layoutSubtreeIfNeeded()
    }

    private func exercise(_ host: EidosHost) async throws {
        send("initial", to: host)
        requireLabel("History · Test")
        let original = button(visit)
        let query = field()
        try await wait { query.currentEditor() != nil }
        let input = editor(query)
        precondition(input.string.isEmpty)
        input.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        try await expect("edit:1")
        stale(original)
        for (step, message) in [("loading", "Loading History"), ("empty", "No matching visits in the past 90 days.")] {
            send(step, to: host)
            requireLabel(message)
            precondition(!buttons().contains { $0.accessibilityLabel() == visit })
            precondition(editor(query) === input && input.string == "x")
        }
        input.deleteBackward(nil)
        try await expect("edit:2")
        send("reset", to: host)
        precondition(editor(query) === input && input.string.isEmpty)
        let fresh = button(visit)
        precondition(fresh !== original)
        fresh.performClick(nil)
        try await expect("open")
        for step in ["unavailable", "repeat"] {
            send(step, to: host)
            requireLabel("History")
            requireLabel("Profile unavailable")
            precondition(query.window == nil && query.currentEditor() == nil)
            precondition(
                !controls(pane, NSTextField.self).contains {
                    $0.isEditable
                        || ["History · Test", "Visit", "https://visits.invalid/", "Today"].contains($0.stringValue)
                })
            precondition(buttons().count == 1 && button("Done").window === window)
            stale(original)
            stale(fresh)
        }
        let done = button("Done")
        done.performClick(nil)
        try await expect("done")
        send("close", to: host)
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(controls(pane, NSTextField.self).isEmpty && buttons().isEmpty)
        stale(done)
        precondition(host.close() == nil && !host.updateSnapshot(Data("initial".utf8)) && pending.isEmpty)
    }

    private func run() async throws {
        Self.requireGuest()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = pane
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        precondition(window.makeFirstResponder(pane) && window.firstResponder === pane)
        guard let pointer = aven_history_probe_create() else { fatalError("Missing History factory") }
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
                try await HistoryHost().run()
                print("PASS AppKit History")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
