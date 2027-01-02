import AppKit
import EidosHost

/// Disposable guest only. Verify synthetic Recent Tabs rows without physical input.
@main
@MainActor
private final class RecentHost {
    private let owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    private let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-recent"],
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

    private func controls<T: NSControl>(_ view: NSView, _ type: T.Type) -> [T] {
        view.subviews.flatMap { child -> [T] in
            if let control = child as? T { return [control] }
            return controls(child, type)
        }
    }

    private func visible(_ view: NSView) -> Bool {
        view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
    }

    private func rows(_ root: NSView, revision: Int) -> [NSButton] {
        requireKey()
        let all = controls(root, NSButton.self)
        let count = revision == 3 ? 1 : 2
        let selected = revision == 2 ? 1 : 0
        let labels = revision == 3 ? ["Last", "More"] : ["Same", "General"]
        let text = controls(root, NSTextField.self)
        precondition(all.count == count && text.count == 2 + count * 2 && text.allSatisfy(visible))
        precondition(text.contains { $0.stringValue == "Recent Tabs" })
        precondition(text.contains { $0.stringValue == "\(selected+1) of \(count)" })
        let ordered = all.sorted { a, b in
            let y = a.convert(a.bounds, to: root).midY
            let other = b.convert(b.bounds, to: root).midY
            return root.isFlipped ? y < other : y > other
        }
        for (index, button) in ordered.enumerated() {
            let spoken = labels.joined(separator: ", ") + ", \(index+1) of \(count)"
            precondition(visible(button) && button.isEnabled && button.target != nil && button.action != nil)
            precondition(
                button.accessibilityLabel() == spoken && button.isAccessibilitySelected() == (selected == index))
            precondition(controls(button, NSTextField.self).map(\.stringValue) == labels)
        }
        return ordered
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
        }
    }

    private func exercise() async throws {
        requireKey()
        let pointer = Data(owner.utf8).withUnsafeBytes { first in
            Data(session.utf8).withUnsafeBytes { second in
                aven_recent_probe_create(
                    EidosBytes(data: first.bindMemory(to: UInt8.self).baseAddress, len: first.count),
                    EidosBytes(data: second.bindMemory(to: UInt8.self).baseAddress, len: second.count))
            }
        }
        guard let pointer else { fatalError("Missing recent factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] bytes in self?.pending.append(bytes) }
        host.lifecycle(0)
        host.resize(CGSize(width: 480, height: 300))
        window.contentView?.addSubview(host.root)
        func empty() {
            precondition(controls(host.root, NSButton.self).isEmpty && controls(host.root, NSTextField.self).isEmpty)
        }
        empty()
        var previous: [() -> Void] = []
        for revision in 1...3 {
            requireKey()
            precondition(host.updateSnapshot(Data(String(revision).utf8)))
            for stale in previous { stale() }
            let current = rows(host.root, revision: revision)
            precondition(pending.isEmpty)
            previous = current.map(queued)
            if revision == 3 { break }
            let index = revision == 1 ? 1 : 0
            current[index].performClick(nil)
            if revision == 1 {
                current[1].performClick(nil)
                current[0].performClick(nil)
            }
            try await wait { !self.pending.isEmpty }
            precondition(current.allSatisfy { !$0.isEnabled })
            let expected = "1|\(owner)|\(session)|\(revision)|pick|\(index)"
            precondition(pending == [Data(expected.utf8)])
            pending.removeAll()
        }
        precondition(host.updateSnapshot(Data()))
        empty()
        for stale in previous { stale() }
        precondition(host.close() == nil)
        host.root.removeFromSuperview()
        for stale in previous { stale() }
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
                try await RecentHost().run()
                print("PASS AppKit recent tabs, scoped picks, stale actions and retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
