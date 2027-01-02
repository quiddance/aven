import AppKit
import EidosHost

/// Disposable guest only. Dispatch synthetic actions to their own targets without physical input.
@main
@MainActor
private final class SidebarSettingsHost {
    private let owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    private let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-sidebar"],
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

    private func controls<T: NSView>(_ view: NSView, _ type: T.Type) -> [T] {
        view.subviews.flatMap { child -> [T] in
            if let control = child as? T { return [control] }
            return controls(child, type)
        }
    }

    private func verify(_ host: EidosHost, title: String?, position: Int?, fullURL: Bool?) -> [NSControl] {
        host.root.layoutSubtreeIfNeeded()
        let fields = controls(host.root, NSTextField.self)
        let menus = controls(host.root, NSPopUpButton.self)
        let switches = controls(host.root, NSSwitch.self)
        precondition(menus.count == (position == nil ? 0 : 1))
        precondition(switches.count == (fullURL == nil ? 0 : 1))
        var labels: [String] = []
        if let title { labels.append(title) }
        if let position {
            labels.append("Sidebar position")
            let menu = menus[0]
            precondition(menu.accessibilityLabel() == "Sidebar position")
            precondition(menu.itemTitles == ["Left", "Right"] && menu.indexOfSelectedItem == position)
            precondition(menu.itemArray.allSatisfy { $0.isEnabled && $0.target != nil && $0.action != nil })
        }
        if let fullURL {
            let label = "Show full URL in the address bar"
            labels.append(label)
            precondition(switches[0].accessibilityLabel() == label && switches[0].state == (fullURL ? .on : .off))
        }
        precondition(fields.map(\.stringValue).sorted() == labels.sorted(), "Unexpected General labels")
        if #available(macOS 26, *), let title {
            let heading = fields.first { $0.stringValue == title }
            precondition(
                heading?.accessibilityRole() == .headingRole && heading?.cell?.accessibilityRole() == .headingRole)
        }
        let inputs: [NSControl] = menus + switches
        precondition(inputs.allSatisfy(\.isEnabled))
        for view in inputs + fields {
            precondition(view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty)
        }
        return inputs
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

    private func exercise() async throws {
        requireKey()
        let pointer = Data(owner.utf8).withUnsafeBytes { first in
            Data(session.utf8).withUnsafeBytes { second in
                aven_sidebar_settings_probe_create(
                    EidosBytes(data: first.bindMemory(to: UInt8.self).baseAddress, len: first.count),
                    EidosBytes(data: second.bindMemory(to: UInt8.self).baseAddress, len: second.count))
            }
        }
        guard let pointer else { fatalError("Missing SidebarSettings factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] bytes in self?.pending.append(bytes) }
        host.lifecycle(0)
        host.resize(CGSize(width: 480, height: 300))
        window.contentView?.addSubview(host.root)
        _ = verify(host, title: nil, position: nil, fullURL: nil)
        let frames: [(String?, Int?, Bool?, String?)] = [
            ("Sidebar and address bar", 0, false, "position|right"),
            (nil, nil, nil, nil),
            ("Address bar", nil, false, "fullURL|1"),
            ("Sidebar", 1, nil, "position|left"),
            ("Sidebar and address bar", 0, true, nil),
        ]
        var previous: [NSControl] = []
        var stale: [() -> Void] = []
        for (index, frame) in frames.enumerated() {
            requireKey()
            let revision = String(index + 1)
            precondition(host.updateSnapshot(Data(revision.utf8)))
            precondition(previous.allSatisfy { $0.window == nil })
            stale.forEach { $0() }
            let (title, position, fullURL, suffix) = frame
            previous = verify(host, title: title, position: position, fullURL: fullURL)
            let actions = previous.map { control -> () -> Void in
                if let menu = control as? NSPopUpButton { return action(menu, at: 1 - menu.indexOfSelectedItem) }
                guard let toggle = control as? NSSwitch else { fatalError("Unknown control") }
                return action(toggle)
            }
            stale.append(contentsOf: actions)
            precondition(pending.isEmpty)
            if let suffix {
                actions[0]()
                try await wait { !self.pending.isEmpty }
                precondition(previous.allSatisfy { !$0.isEnabled })
                actions.forEach { $0() }
                let expected = "1|" + owner + "|" + session + "|" + revision + "|" + suffix
                precondition(pending == [Data(expected.utf8)])
                pending.removeAll()
            }
        }
        precondition(host.updateSnapshot(Data()))
        _ = verify(host, title: nil, position: nil, fullURL: nil)
        precondition(previous.allSatisfy { $0.window == nil })
        stale.forEach { $0() }
        precondition(host.close() == nil)
        host.root.removeFromSuperview()
        stale.forEach { $0() }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty)
    }

    private func run() async throws {
        Self.requireGuest()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.autorecalculatesKeyViewLoop = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        try await exercise()
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                try await SidebarSettingsHost().run()
                print("PASS AppKit Sidebar settings, scoped changes, stale actions and retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
