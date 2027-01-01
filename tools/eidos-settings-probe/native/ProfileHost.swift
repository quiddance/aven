import AppKit
import CoreText
import EidosHost

/// Guest-only AppKit interactions with the synthetic Profiles pane.
@main
@MainActor
private final class ProfileHost {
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
        guard CommandLine.arguments.dropFirst() == ["--guest-profiles"],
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

    private func button(_ label: String) -> NSButton {
        requireKey()
        let matches = descendants(pane).compactMap { $0 as? NSButton }.filter { $0.accessibilityLabel() == label }
        guard matches.count == 1, let button = matches.first, visible(button), button.isEnabled,
            button.target != nil, button.action != nil
        else { fatalError("Invalid Settings button: " + label) }
        return button
    }

    // Keep the target alive to exercise a queued action even after its menu is detached.
    private func action(_ button: NSPopUpButton, at index: Int) -> () -> Void {
        guard let item = button.item(at: index), let selector = item.action, let target = item.target else {
            fatalError("Missing menu action")
        }
        return {
            self.requireKey()
            precondition(NSApp.sendAction(selector, to: target, from: item))
        }
    }

    // Capture the original target and selector to simulate delivery after replacement.
    private func action(_ control: NSSwitch) -> () -> Void {
        guard let target = control.target, let selector = control.action else { fatalError("Missing switch target") }
        let next: NSControl.StateValue = control.state == .on ? .off : .on
        return {
            self.requireKey()
            control.state = next
            precondition(NSApp.sendAction(selector, to: target, from: control))
        }
    }

    private func exercise(_ host: EidosHost) async throws {
        let picker = "Browsing profile"
        let ask = "Ask where to save each download"
        let folder = "Choose download location"
        let count = "Spaces using this profile: "
        var stale: (() -> Void)?
        for step in 1...5 {
            requireKey()
            precondition(pending.isEmpty && host.updateSnapshot(Data(String(step).utf8)))
            pane.layoutSubtreeIfNeeded()
            stale?()
            precondition(pending.isEmpty, "Retired Profiles control emitted an intent")
            let general = button("General")
            precondition(general.isAccessibilitySelected() == (step == 5))
            precondition(button("Profiles").isAccessibilitySelected() == (step != 5))
            let views = descendants(pane)
            let menus = views.compactMap { $0 as? NSPopUpButton }.filter { $0.accessibilityLabel() == picker }
            let switches = views.compactMap { $0 as? NSSwitch }.filter { $0.accessibilityLabel() == ask }
            let counts = views.compactMap { $0 as? NSTextField }.filter { $0.stringValue.hasPrefix(count) }
            let management = views.compactMap { $0 as? NSButton }.filter {
                $0.title == "Manage Profiles" || $0.accessibilityLabel() == "Manage Profiles"
            }
            if step == 5 {
                precondition(menus.isEmpty && switches.isEmpty && counts.isEmpty && management.isEmpty)
                precondition(
                    !views.compactMap { $0 as? NSButton }.contains {
                        $0.accessibilityLabel() == folder
                    })
                break
            }

            let other = step == 2 || step == 3
            guard management.count == 1, let manage = management.first, visible(manage), manage.isEnabled,
                menus.count == 1, let menu = menus.first, visible(menu), menu.isEnabled,
                menu.itemTitles == ["Test", "Test"], menu.indexOfSelectedItem == (other ? 1 : 0),
                menu.itemArray.allSatisfy({ $0.isEnabled && $0.target != nil && $0.action != nil }),
                switches.count == 1, let toggle = switches.first, visible(toggle), toggle.isEnabled,
                toggle.state == (step == 2 ? .on : .off),
                counts.count == 1, let label = counts.first, visible(label),
                label.stringValue == count + (other ? "0" : "2")
            else { fatalError("Incorrect selected profile or preferences") }
            let choose = button(folder)
            let captions = descendants(choose).compactMap { $0 as? NSTextField }.filter { visible($0) }
            precondition(captions.map(\.stringValue) == [other ? "Second folder" : "First folder"])

            let select = action(menu, at: other ? 0 : 1)
            let change = action(toggle)
            stale = {
                precondition(menu.window == nil && toggle.window == nil && choose.window == nil)
                precondition(choose.target == nil && choose.action == nil)
                select()
                change()
                choose.performClick(nil)
            }
            if step == 4 {
                general.performClick(nil)
                try await expect("general")
            } else if step == 2 {
                change()
                try await expect("ask")
            } else {
                select()
                try await expect(other ? "original" : "other")
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty, "Unexpected Profiles event after dismissal")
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
        guard let pointer = aven_profiles_probe_create(1) else { fatalError("Missing Profiles factory") }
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
                try await ProfileHost().run()
                print("PASS AppKit Profiles")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
