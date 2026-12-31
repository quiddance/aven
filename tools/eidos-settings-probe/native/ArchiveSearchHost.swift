import AppKit
import EidosHost

/// Synthetic inputs only. The factory emits generation markers with no archive service.
@main
@MainActor
private final class ArchiveSearchHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 600), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 480, height: 600))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-archive"],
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
        precondition(pending == [Data(marker.utf8)], "Unexpected archive event")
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
            query.accessibilityLabel() == "Search Archived Tabs…", query.window === window,
            query.isEnabled, !query.isHiddenOrHasHiddenAncestor, !query.visibleRect.isEmpty
        else { fatalError("Missing Archive field") }
        return query
    }

    private func editor(_ query: NSTextField) -> NSTextView {
        requireKey()
        guard field() === query, let input = query.currentEditor() as? NSTextView,
            input === window.firstResponder, input.isEditable, !input.hasMarkedText()
        else { fatalError("Lost Archive editor") }
        return input
    }

    private func buttons() -> [NSButton] { controls(pane, NSButton.self) }

    private func result(all: Bool) -> NSButton {
        let rows = buttons().filter { $0.accessibilityLabel()?.hasPrefix("Restore ") == true }
        let titles = [
            "Restore 東京, archive.invalid · recent", "Restore Internal, settings · earlier · Unavailable",
            "Restore Archived Tab, archive.invalid · earlier",
        ]
        precondition(rows.compactMap { $0.accessibilityLabel() } == (all ? titles : [titles[0]]))
        precondition(rows.map(\.isEnabled) == (all ? [true, false, true] : [true]))
        precondition(rows.allSatisfy { !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty })
        return rows[0]
    }

    private func stale(_ row: NSButton) {
        requireKey()
        precondition(row.window == nil && row.target == nil && row.action == nil)
        row.performClick(nil)
        precondition(pending.isEmpty)
    }

    private func send(_ step: String, to host: EidosHost) {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)), "Rejected Archive step")
        pane.layoutSubtreeIfNeeded()
    }

    private func exercise(_ host: EidosHost) async throws {
        send("initial", to: host)
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        let query = field()
        let original = result(all: true)
        let originals = buttons()
        precondition(window.firstResponder === pane && query.currentEditor() == nil && query.stringValue.isEmpty)
        precondition(buttons().count == 3 && window.makeFirstResponder(query))
        let input = editor(query)
        input.insertText("東京", replacementRange: NSRange(location: 0, length: 0))
        try await expect("edit:1")
        originals.forEach(stale)
        let selection = NSRange(location: 1, length: 1)
        input.setSelectedRange(selection)
        for step in ["match", "refresh"] {
            send(step, to: host)
            precondition(editor(query) === input && input.string == "東京" && input.selectedRange() == selection)
            precondition(result(all: false) !== original)
        }
        let match = result(all: false)
        input.insertText("x", replacementRange: NSRange(location: 2, length: 0))
        try await expect("edit:2")
        stale(match)
        for step in ["empty", "empty-again"] {
            send(step, to: host)
            precondition(editor(query) === input && input.string == "東京x")
            let labels = controls(host.root, NSTextField.self).filter { $0.stringValue == "No Archived Tabs" }
            precondition(labels.count == 1 && !labels[0].isHiddenOrHasHiddenAncestor && !labels[0].visibleRect.isEmpty)
            precondition(buttons().count == 1)
        }
        guard let clear = buttons().first, clear.title == "Clear Search",
            clear.accessibilityLabel()?.isEmpty != false || clear.accessibilityLabel() == clear.title,
            clear.isEnabled, !clear.isHiddenOrHasHiddenAncestor, !clear.visibleRect.isEmpty
        else { fatalError("Missing Clear Search") }
        precondition(window.makeFirstResponder(pane) && window.firstResponder === pane && query.currentEditor() == nil)
        requireKey()
        clear.performClick(nil)
        try await expect("clear:3")
        try await wait { query.currentEditor() != nil }
        precondition(editor(query).string.isEmpty && clear.window == nil)
        stale(clear)
        send("reset", to: host)
        precondition(editor(query).string.isEmpty && buttons().count == 3)
        stale(original)
        stale(match)
        let fresh = result(all: true)
        let refreshed = buttons()
        fresh.performClick(nil)
        try await expect("restore:3")
        send("close", to: host)
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(query.window == nil && query.currentEditor() == nil && buttons().isEmpty)
        refreshed.forEach(stale)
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
        guard let pointer = aven_archive_search_probe_create() else { fatalError("Missing Archive factory") }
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
                try await ArchiveSearchHost().run()
                print("PASS AppKit Archive search, retained selection, clear focus, stale rows and close")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
