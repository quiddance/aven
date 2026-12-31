import AppKit
import EidosHost

/// Disposable guest only. Dispatch menu items to their own targets without physical input.
@main
@MainActor
private final class SwitcherHost {
    private let owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    private let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-switcher"],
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

    private func choices(_ view: NSView) -> [NSPopUpButton] {
        if let button = view as? NSPopUpButton { return [button] }
        return view.subviews.flatMap(choices)
    }

    private func verify(_ host: EidosHost, selected: [Int]) -> [NSPopUpButton] {
        let controls = choices(host.root)
        precondition(controls.count == 3)
        let expected = [
            ("View", ["List", "Gallery"]),
            ("Number of tabs", ["3", "5", "7"]),
            ("Include tabs from", ["Current Space", "All Spaces"]),
        ]
        return zip(expected, selected).map { pair, index in
            let (label, titles) = pair
            guard let button = controls.first(where: { $0.accessibilityLabel() == label }),
                button.window === window, !button.isHiddenOrHasHiddenAncestor, button.isEnabled,
                !button.visibleRect.isEmpty, button.itemTitles == titles, button.indexOfSelectedItem == index,
                button.titleOfSelectedItem == titles[index],
                button.itemArray.allSatisfy({ $0.isEnabled && $0.target != nil && $0.action != nil })
            else { fatalError("Invalid switcher menu: " + label) }
            return button
        }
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

    private func exercise() async throws {
        requireKey()
        let pointer = Data(owner.utf8).withUnsafeBytes { first in
            Data(session.utf8).withUnsafeBytes { second in
                aven_switcher_probe_create(
                    EidosBytes(data: first.bindMemory(to: UInt8.self).baseAddress, len: first.count),
                    EidosBytes(data: second.bindMemory(to: UInt8.self).baseAddress, len: second.count))
            }
        }
        guard let pointer else { fatalError("Missing switcher factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] bytes in self?.pending.append(bytes) }
        host.lifecycle(0)
        host.resize(CGSize(width: 480, height: 300))
        window.contentView?.addSubview(host.root)
        precondition(choices(host.root).isEmpty)
        var previous: [NSPopUpButton] = []
        var stale: (() -> Void)?
        let changes = [(0, 1, "layout|gallery"), (1, 2, "count|7"), (2, 0, "scope|currentSpace")]
        for (step, selected) in [[0, 1, 1], [1, 1, 1], [1, 2, 1], [1, 2, 0]].enumerated() {
            requireKey()
            let revision = String(step + 1)
            precondition(host.updateSnapshot(Data(revision.utf8)))
            precondition(previous.allSatisfy { $0.window == nil })
            stale?()
            let menus = verify(host, selected: selected)
            previous = menus
            precondition(pending.isEmpty)
            if step == changes.count { break }
            let (index, value, suffix) = changes[step]
            let choose = action(menus[index], at: value)
            stale = action(menus[index], at: selected[index])
            choose()
            try await wait { !self.pending.isEmpty }
            precondition(menus.allSatisfy { !$0.isEnabled })
            stale?()
            precondition(self.pending == [Data(("1|" + owner + "|" + session + "|" + revision + "|" + suffix).utf8)])
            pending.removeAll()
        }
        let retired = action(previous[0], at: 0)
        precondition(host.updateSnapshot(Data()))
        precondition(choices(host.root).isEmpty && previous.allSatisfy { $0.window == nil })
        retired()
        precondition(host.close() == nil)
        host.root.removeFromSuperview()
        retired()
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
                try await SwitcherHost().run()
                print("PASS AppKit switcher menus, scoped changes, stale actions and retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
