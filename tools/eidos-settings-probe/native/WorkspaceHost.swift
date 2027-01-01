import AppKit
import AvenKit
import CoreText
import EidosHost

/// Guest-only AppKit interactions with the synthetic shared workspace.
@main
@MainActor
private final class WorkspaceHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1080, height: 670), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 1080, height: 670))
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
        precondition(pending == [Data(marker.utf8)], "Unexpected workspace event")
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

    private func button(_ id: String) -> NSButton {
        requireKey()
        let matches = descendants(pane).compactMap { $0 as? NSButton }.filter { $0.accessibilityIdentifier() == id }
        guard matches.count == 1, let button = matches.first, visible(button), button.isEnabled,
            button.target != nil, button.action != nil
        else { fatalError("Missing or inaccessible workspace button \(id)") }
        return button
    }

    private func label(_ title: String) {
        let fields = descendants(pane).compactMap { $0 as? NSTextField }
        precondition(fields.contains { $0.stringValue == title && visible($0) }, "Missing workspace text \(title)")
    }

    private func click(_ control: NSButton, expecting marker: String) async throws {
        requireKey()
        precondition(pending.isEmpty && visible(control) && control.isEnabled)
        control.performClick(nil)
        try await expect(marker)
        pane.layoutSubtreeIfNeeded()
    }

    private func stale(_ controls: [NSButton]) async throws {
        requireKey()
        for control in controls {
            precondition(control.window == nil && control.target == nil && control.action == nil)
            control.performClick(nil)
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty, "Detached workspace control emitted an intent")
    }

    private func exercise(_ host: EidosHost) async throws {
        let tabID = "Spaces-AAAAAAAA-BBBB-CCCC-DDDD-000000000001-tab-AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
        try await Task.sleep(for: .milliseconds(100))
        pane.layoutSubtreeIfNeeded()
        let heading = button("space-pins-disclosure")
        precondition(heading.accessibilityLabel() == "Work")
        try await click(heading, expecting: "collapse")
        heading.performClick(nil)
        precondition(pending.isEmpty)
        precondition(host.updateSnapshot(Data("show-recent".utf8)))
        pane.layoutSubtreeIfNeeded()
        label("Interrupted.zip")
        label("Done.txt")
        precondition(host.updateSnapshot(Data("hide-recent".utf8)))
        pane.layoutSubtreeIfNeeded()
        let fields = descendants(pane).compactMap { $0 as? NSTextField }
        precondition(!fields.contains { $0.stringValue == "Interrupted.zip" && visible($0) })
        let downloads = button("sidebar.downloads")
        precondition(downloads.accessibilityLabel() == "Downloads")
        try await click(downloads, expecting: "downloads")
        label("Interrupted.zip")
        label("Blocked.zip")
        label("Done.txt")
        try await stale([downloads, heading])
        let back = button("library.back")
        let spaces = button("library.spaces")
        let archive = button("library.archived")
        try await click(archive, expecting: "archive")
        label("東京")
        let rows = descendants(pane).compactMap { $0 as? NSButton }.filter {
            $0.accessibilityLabel()?.hasPrefix("Restore 東京,") == true
        }
        precondition(rows.count == 1 && visible(rows[0]) && rows[0].isEnabled)
        precondition(button("library.back") === back && button("library.spaces") === spaces)
        try await click(spaces, expecting: "spaces")
        try await stale(rows)
        label("Work")
        label("Private Space Locked")
        label("Draft")
        precondition(button("library.back") === back && button("library.archived") === archive)
        let tab = button(tabID)
        try await click(back, expecting: "back")
        try await stale([back, spaces, archive, tab])
        try await click(button("sidebar.downloads"), expecting: "downloads")
        label("Interrupted.zip")
        let reopened = button("library.spaces")
        try await click(reopened, expecting: "spaces")
        let current = button(tabID)
        precondition(current !== tab && reopened !== spaces)
        try await stale([tab, spaces, back])
        try await click(current, expecting: "tab")
        try await stale([current, reopened])
        precondition(button("sidebar.downloads").accessibilityLabel() == "Downloads")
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
        guard let pointer = aven_workspace_probe_create(1) else { fatalError("Missing workspace factory") }
        let registry = EidosNativeRegistry()
        for key in ["play.fill", "pause.fill"] {
            precondition(AvenIconCatalog.commands(for: key)?.isEmpty == false)
            registry.registerTemplateImage(key, image: AvenIcon.image(key, size: 16))
        }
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
                try await WorkspaceHost().run()
                print("PASS AppKit workspace")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
