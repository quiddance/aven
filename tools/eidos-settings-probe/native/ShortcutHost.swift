import AppKit
import CoreText
import EidosHost

/// Guest-only AppKit interactions with the synthetic Shortcuts pane.
@main
@MainActor
private final class ShortcutHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 880, height: 720), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 880, height: 720))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-workspace"],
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
        precondition(pending == [Data(marker.utf8)], "Unexpected Shortcuts event")
        pending.removeAll()
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func visible(_ view: NSView) -> Bool {
        let rect = view.convert(view.bounds, to: pane)
        return view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
            && !rect.isEmpty && pane.bounds.contains(rect)
    }

    private func button(_ label: String, enabled: Bool = true) -> NSButton {
        requireKey()
        let matches = descendants(pane).compactMap { $0 as? NSButton }.filter { $0.accessibilityLabel() == label }
        guard matches.count == 1, let button = matches.first, visible(button), button.isEnabled == enabled,
            !enabled || (button.target != nil && button.action != nil)
        else { fatalError("Invalid Settings button: " + label) }
        return button
    }

    private func snapshot(_ step: String, on host: EidosHost) {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)))
        pane.layoutSubtreeIfNeeded()
        let general = step == "6"
        precondition(button("General").isAccessibilitySelected() == general)
        precondition(button("Shortcuts").isAccessibilitySelected() != general)
        let labels = descendants(pane).compactMap { $0 as? NSTextField }.filter { visible($0) }.map(\.stringValue)
        precondition(labels.contains("New Tab…") != general)
    }

    // Keep the original selector as well as the button to exercise queued delivery.
    private func staleAction(_ button: NSButton) -> () -> Void {
        guard let target = button.target, let selector = button.action else { fatalError("Missing shortcut target") }
        return {
            self.requireKey()
            precondition(button.window == nil && button.target == nil && button.action == nil)
            button.performClick(nil)
            precondition(NSApp.sendAction(selector, to: target, from: button))
        }
    }

    private func exercise(_ host: EidosHost) async throws {
        var stale: (() -> Void)?
        let actions = [
            ("1", "Shortcut: ⌘T", "record"),
            ("2", "Disable New Tab…", "disable"),
            ("3", "Reset New Tab…", "reset"),
            ("4", "Reset All Shortcuts…", "confirm"),
            ("5", "General", "general"),
        ]
        for (step, label, marker) in actions {
            snapshot(step, on: host)
            stale?()
            precondition(pending.isEmpty)
            let record = button(step == "3" ? "Shortcut: Record Shortcut" : "Shortcut: ⌘T")
            if step == "1" {
                button("Reset New Tab…", enabled: false).performClick(nil)
                precondition(pending.isEmpty)
            }
            let control = button(label)
            // Keep a still-enabled shortcut when navigating to General.
            stale = staleAction(step == "5" ? record : control)
            control.performClick(nil)
            try await expect(marker)
        }
        snapshot("6", on: host)
        stale?()
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty, "Retired Shortcuts button emitted an intent")
        precondition(host.close() == nil && pending.isEmpty)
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
        guard let pointer = aven_shortcuts_probe_create(1) else { fatalError("Missing Shortcuts factory") }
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
                try await ShortcutHost().run()
                print("PASS AppKit Shortcuts")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
