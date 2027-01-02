import AppKit
import AvenCore
import AvenKit
import EidosHost

/// Guest-only New Space form with synthetic data and marker-only intents.
@main
@MainActor
private final class SpaceCreationHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 590), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 460, height: 590))
    private var pending: [Data] = []

    private static var icons: Bool { CommandLine.arguments.dropFirst() == ["--guest-space-creation-icons"] }

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard icons || CommandLine.arguments.dropFirst() == ["--guest-space-creation"],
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
        precondition(pending == [Data(marker.utf8)], "Unexpected New Space event")
        pending.removeAll()
    }

    private func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child -> [T] in
            if let control = child as? T { return [control] }
            return controls(child, type)
        }
    }

    private let failure = "The Space was not created. Check the profile and VPN connection, then try again."

    private func visible(_ view: NSView) -> Bool {
        view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
            && pane.bounds.contains(view.convert(view.bounds, to: pane))
    }

    private func field(_ label: String, _ text: String) -> NSTextField {
        let fields = controls(pane, NSTextField.self).filter { $0.isEditable && $0.accessibilityLabel() == label }
        guard fields.count == 1, let field = fields.first, visible(field), field.isEnabled,
            (field.currentEditor()?.string ?? field.stringValue) == text
        else { fatalError("Invalid field: " + label) }
        return field
    }

    private func button(_ label: String, enabled: Bool = true) -> NSButton {
        requireKey()
        let buttons = controls(pane, NSButton.self).filter { $0.accessibilityLabel() == label }
        guard buttons.count == 1, let button = buttons.first, visible(button), button.isEnabled == enabled,
            button.target != nil, button.action != nil
        else { fatalError("Invalid button: " + label) }
        return button
    }

    private func check(_ index: Int, name: String = "Atlas", profile: String? = nil, failed: Bool = false)
        -> NSPopUpButton
    {
        requireKey()
        pane.layoutSubtreeIfNeeded()
        let menus = controls(pane, NSPopUpButton.self)
        guard menus.count == 1, let menu = menus.first, visible(menu), menu.isEnabled,
            menu.accessibilityLabel() == "Profile", menu.itemTitles == ["Work", "Work", "New Profile…"],
            menu.indexOfSelectedItem == index,
            menu.itemArray.allSatisfy({ $0.isEnabled && $0.target != nil && $0.action != nil })
        else { fatalError("Invalid profile choices") }
        let fields = controls(pane, NSTextField.self)
        precondition(fields.filter(\.isEditable).count == (index == 2 ? 2 : 1))
        _ = field("Name", name)
        if let profile { _ = field("Profile name", profile) }
        let errors = fields.filter { $0.stringValue == failure }
        precondition(failed ? errors.count == 1 && visible(errors[0]) : errors.isEmpty)
        _ = button("Create", enabled: !name.isEmpty && profile?.isEmpty != true)
        _ = button("Cancel")
        precondition(pending.isEmpty)
        return menu
    }

    private func replace(_ field: NSTextField, with text: String, expecting marker: String) async throws {
        requireKey()
        guard window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView,
            editor === window.firstResponder, editor.isEditable, !editor.hasMarkedText()
        else { fatalError("Missing active name editor") }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await expect(marker)
    }

    // Retain the item target so a queued selection can arrive after removal.
    private func selection(_ menu: NSPopUpButton, _ index: Int) -> () -> Void {
        guard let item = menu.item(at: index), let target = item.target, let selector = item.action
        else { fatalError("Missing Profile action") }
        return {
            self.requireKey()
            precondition(NSApp.sendAction(selector, to: target, from: item))
        }
    }

    private func send(_ step: String, to host: EidosHost) {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)), "Rejected New Space step")
        pane.layoutSubtreeIfNeeded()
    }

    private func stale(_ field: NSTextField) {
        requireKey()
        precondition(field.window == nil && field.currentEditor() == nil && field.delegate == nil)
        precondition(field.target == nil && field.action == nil && pending.isEmpty)
    }

    private func stale(_ button: NSButton) {
        requireKey()
        precondition(button.window == nil && button.target == nil && button.action == nil)
        button.performClick(nil)
        precondition(pending.isEmpty)
    }

    private func artwork(_ button: NSButton, _ keys: [String]) {
        let images = controls(button, NSImageView.self)
        precondition(images.count == keys.count)
        for key in keys {
            guard let expected = AvenIcon.image(key, size: 16).tiffRepresentation,
                images.contains(where: { view in
                    guard visible(view), !view.isAccessibilityElement(), let image = view.image else { return false }
                    return image.isTemplate && image.tiffRepresentation == expected
                })
            else { fatalError("Missing New Space artwork: " + key) }
        }
    }

    private func checkCollapsed(_ symbol: String) -> NSButton {
        pane.layoutSubtreeIfNeeded()
        let toggle = button("Choose Space icon")
        precondition(toggle.accessibilityValue() as? String == "Collapsed")
        artwork(toggle, [symbol, "chevron.down"])
        precondition(
            !controls(pane, NSButton.self).contains { ["Circle", "Home"].contains($0.accessibilityLabel() ?? "") })
        precondition(pending.isEmpty)
        return toggle
    }

    private func exerciseIcons(retry: Bool) async throws {
        let toggle = checkCollapsed(retry ? "house.fill" : "circle.fill")
        toggle.performClick(nil)
        try await wait {
            self.controls(self.pane, NSButton.self).contains { $0.accessibilityLabel() == "Home" && self.visible($0) }
        }
        pane.layoutSubtreeIfNeeded()
        let circle = button("Circle")
        let home = button("Home")
        precondition(circle.enclosingScrollView?.accessibilityLabel() == "Icons")
        precondition(home.enclosingScrollView === circle.enclosingScrollView)
        artwork(circle, ["circle.fill"])
        artwork(home, ["house.fill"])
        precondition(circle.isAccessibilitySelected() == !retry && home.isAccessibilitySelected() == retry)
        precondition(pending.isEmpty)
        if !retry {
            home.performClick(nil)
            try await expect("preset")
        }
        pane.layoutSubtreeIfNeeded()
        precondition(home.isAccessibilitySelected() && !circle.isAccessibilitySelected())
        precondition(toggle.accessibilityValue() as? String == "Expanded")
        artwork(toggle, ["house.fill", "chevron.up"])
        toggle.performClick(nil)
        try await wait { circle.window == nil && home.window == nil }
        stale(circle)
        stale(home)
        _ = checkCollapsed("house.fill")
    }

    private func exercise(_ host: EidosHost) async throws {
        send("1", to: host)
        _ = check(0, name: "")
        let name = field("Name", "")
        try await wait { name.currentEditor() != nil }
        try await replace(name, with: "Atlas", expecting: "named")
        if Self.icons { try await exerciseIcons(retry: false) }
        selection(check(0), 1)()
        try await expect("other")
        selection(check(1), 2)()
        try await expect("inline")
        _ = check(2, profile: "")
        let draft = field("Profile name", "")
        try await replace(draft, with: "Studio", expecting: "draft")
        selection(check(2, profile: "Studio"), 0)()
        try await expect("existing")
        stale(draft)
        selection(check(0), 2)()
        try await expect("restored")
        let original = check(2, profile: "Studio")
        let queued = selection(original, 1)
        let profile = field("Profile name", "Studio")
        let create = button("Create")
        let cancel = button("Cancel")
        create.performClick(nil)
        try await expect("create")

        send("2", to: host)
        stale(name)
        stale(profile)
        precondition(original.window == nil)
        queued()
        stale(create)
        stale(cancel)
        let retry = check(2, profile: "Studio", failed: true)
        if Self.icons { try await exerciseIcons(retry: true) }
        let retryName = field("Name", "Atlas")
        let retryProfile = field("Profile name", "Studio")
        let dismiss = button("Cancel")
        dismiss.performClick(nil)
        try await expect("cancel")

        send("3", to: host)
        precondition(retry.window == nil)
        stale(retryName)
        stale(retryProfile)
        stale(dismiss)
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(controls(pane, NSTextField.self).isEmpty && controls(pane, NSButton.self).isEmpty)
        precondition(pending.isEmpty && host.close() == nil && !host.updateSnapshot(Data("1".utf8)) && pending.isEmpty)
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
        let registry = EidosNativeRegistry()
        if Self.icons {
            for key in SpaceSymbols.presets.map(\.symbol) + ["chevron.up", "chevron.down"] {
                precondition(AvenIconCatalog.commands(for: key)?.isEmpty == false, "Missing Aven template")
                registry.registerTemplateImage(key, image: AvenIcon.image(key, size: 16))
                precondition(registry.hasTemplateImage(key))
            }
        }
        let root = Self.icons ? aven_space_creation_icons_probe_create(1) : aven_space_creation_probe_create(1)
        guard let pointer = root else { fatalError("Missing New Space factory") }
        let host = EidosHost(application: pointer, registry: registry)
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
                try await SpaceCreationHost().run()
                print(icons ? "PASS AppKit New Space icons" : "PASS AppKit New Space")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
