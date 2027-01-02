import AppKit
import CoreText
import EidosHost

/// Guest-only AppKit interactions with the synthetic Shortcuts and Privacy panes.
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
        precondition(pending == [Data(marker.utf8)], "Unexpected Settings event")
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

    private func snapshot(_ step: String, on host: EidosHost, selected: String = "Shortcuts") {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)))
        pane.layoutSubtreeIfNeeded()
        for title in ["General", "Shortcuts", "Privacy"] {
            precondition(button(title).isAccessibilitySelected() == (selected == title))
        }
        let labels = descendants(pane).compactMap { $0 as? NSTextField }.filter { visible($0) }.map(\.stringValue)
        precondition(labels.contains("New Tab…") == (selected == "Shortcuts"))
    }

    // Keep the original selector as well as the button to exercise queued delivery.
    private func staleAction(_ button: NSButton) -> () -> Void {
        guard let target = button.target, let selector = button.action else { fatalError("Missing Settings target") }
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
        snapshot("6", on: host, selected: "General")
        stale?()
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty, "Retired Shortcuts button emitted an intent")
        try await exercisePrivacy(host)
        precondition(host.close() == nil && pending.isEmpty)
    }

    private func toggle(_ title: String, on: Bool, enabled: Bool) -> NSSwitch {
        requireKey()
        let matches = descendants(pane).compactMap { $0 as? NSSwitch }.filter { $0.accessibilityLabel() == title }
        guard matches.count == 1, let control = matches.first, visible(control),
            control.state == (on ? .on : .off), control.isEnabled == enabled
        else { fatalError("Invalid Privacy switch: " + title) }
        return control
    }

    // Drive the native target and retain it for a queued event after replacement.
    private func switchAction(_ control: NSSwitch) -> () -> Void {
        guard let target = control.target, let selector = control.action else { fatalError("Missing Privacy target") }
        let next: NSControl.StateValue = control.state == .on ? .off : .on
        return {
            self.requireKey()
            control.state = next
            precondition(NSApp.sendAction(selector, to: target, from: control))
        }
    }

    private func exercisePrivacy(_ host: EidosHost) async throws {
        button("Privacy").performClick(nil)
        try await expect("privacy")
        let share = "Share diagnostics with Aven"
        let retry = "Retry Turning Off"
        var retired: [() -> Void] = []
        for step in 7...12 {
            snapshot(String(step), on: host, selected: step == 12 ? "General" : "Privacy")
            retired.forEach { $0() }
            retired.removeAll()
            precondition(pending.isEmpty, "Retired Privacy control emitted an intent")
            let views = descendants(pane)
            let labels = views.compactMap { $0 as? NSTextField }.filter { visible($0) }.map(\.stringValue)
            let switches = views.compactMap { $0 as? NSSwitch }.compactMap { $0.accessibilityLabel() }
            let buttons = views.compactMap { $0 as? NSButton }.compactMap { $0.accessibilityLabel() }
            let address = views.compactMap { $0 as? NSTextField }.filter {
                $0.accessibilityLabel() == "Site address for Aven Armour exception"
            }
            precondition(address.count == (step == 11 ? 1 : 0))
            precondition(buttons.contains("Add site exception") == (step == 11))
            let diagnostics = step == 9 || step == 10
            precondition(switches.contains(share) == diagnostics)
            precondition(labels.contains("Diagnostics") == diagnostics)
            precondition(labels.contains("Try again") == (step == 10))
            precondition(buttons.contains(retry) == (step == 10))
            if step == 12 {
                precondition(!labels.contains("example.test") && !labels.contains("Site exceptions"))
                precondition(
                    !switches.contains("Allow ads on example.test")
                        && !buttons.contains("Remove exception for example.test"))
                precondition(!switches.contains("Block ads") && !switches.contains("Block trackers"))
                precondition(!labels.contains("Aven Armour") && !labels.contains("\u{F1F4}"))
                break
            }
            precondition(labels.filter { $0 == "Aven Armour" }.count == 1)
            let marks = views.compactMap { $0 as? NSTextField }.filter { $0.stringValue == "\u{F1F4}" }
            precondition(marks.count == 1 && visible(marks[0]))
            precondition(marks[0].font?.familyName == "Aven Interface Icons" && marks[0].font?.pointSize == 15)
            let ads = toggle("Block ads", on: step == 7, enabled: !diagnostics)
            let trackers = toggle("Block trackers", on: step <= 8, enabled: !diagnostics)
            var controls = [ads, trackers]
            if step == 11 {
                precondition(labels.contains("Site exceptions") && labels.contains("example.test"))
                let field = address[0]
                precondition(visible(field) && field.isEditable && field.isEnabled && field.stringValue.isEmpty)
                precondition(field.placeholderString == "Site address, e.g. example.com")
                _ = button("Add site exception", enabled: false)
                controls.append(toggle("Allow ads on example.test", on: true, enabled: true))
                controls.append(toggle("Allow trackers on example.test", on: false, enabled: true))
                retired.append(staleAction(button("Remove exception for example.test")))
            }
            if diagnostics {
                controls.append(toggle(share, on: step == 10, enabled: step == 9))
            }
            for control in controls {
                let action = switchAction(control)
                if !control.isEnabled {
                    let state = control.state
                    action()
                    precondition(pending.isEmpty && control.state == state)
                }
                retired.append {
                    precondition(control.window == nil && control.target == nil && control.action == nil)
                    action()
                }
            }
            switch step {
            case 7:
                switchAction(ads)()
                try await expect("ads")
            case 8:
                switchAction(trackers)()
                try await expect("trackers")
            case 9:
                switchAction(controls[2])()
                try await expect("diagnostics")
            case 10:
                let control = button(retry)
                retired.append(staleAction(control))
                control.performClick(nil)
                try await expect("retry")
            default:
                button("General").performClick(nil)
                try await expect("general")
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty, "Retired Privacy switch emitted an intent")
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
