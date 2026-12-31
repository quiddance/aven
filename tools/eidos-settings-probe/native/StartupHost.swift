import AppKit
import EidosHost

/// Disposable guest only. Dispatch switch actions to their own targets without physical input.
@main
@MainActor
private final class StartupHost {
    private let owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    private let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-startup"],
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

    private func switches(_ view: NSView) -> [NSSwitch] {
        if let button = view as? NSSwitch { return [button] }
        return view.subviews.flatMap(switches)
    }

    private func verify(_ host: EidosHost, states: [Bool], enabled: [Bool]) -> [NSSwitch] {
        host.root.layoutSubtreeIfNeeded()
        let controls = switches(host.root)
        precondition(controls.count == 2)
        return ["Restore browsing windows when Aven opens", "Warn before quitting"].enumerated().map { index, title in
            guard let control = controls.first(where: { $0.accessibilityLabel() == title }),
                control.window === window, !control.isHiddenOrHasHiddenAncestor, !control.visibleRect.isEmpty,
                control.state == (states[index] ? .on : .off), control.isEnabled == enabled[index]
            else { fatalError("Invalid Startup control: " + title) }
            return control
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
                aven_startup_probe_create(
                    EidosBytes(data: first.bindMemory(to: UInt8.self).baseAddress, len: first.count),
                    EidosBytes(data: second.bindMemory(to: UInt8.self).baseAddress, len: second.count))
            }
        }
        guard let pointer else { fatalError("Missing Startup factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] bytes in self?.pending.append(bytes) }
        host.lifecycle(0)
        host.resize(CGSize(width: 480, height: 300))
        window.contentView?.addSubview(host.root)
        precondition(switches(host.root).isEmpty)
        var previous: [NSSwitch] = []
        var stale: [() -> Void] = []
        let states = [[true, true], [false, true], [false, false], [true, true]]
        let enabled = [[true, true], [true, true], [false, true], [true, false]]
        for step in states.indices {
            requireKey()
            let revision = String(step + 1)
            precondition(host.updateSnapshot(Data(revision.utf8)))
            precondition(previous.allSatisfy { $0.window == nil })
            stale.forEach { $0() }
            let controls = verify(host, states: states[step], enabled: enabled[step])
            previous = controls
            stale = controls.map(action)
            precondition(pending.isEmpty)
            if step < 2 {
                let suffix = step == 0 ? "restore|0" : "warn|0"
                stale[step]()
                try await wait { !self.pending.isEmpty }
                precondition(controls.allSatisfy { !$0.isEnabled })
                stale.forEach { $0() }
                let expected = "1|" + owner + "|" + session + "|" + revision + "|" + suffix
                precondition(pending == [Data(expected.utf8)])
                pending.removeAll()
            } else {
                stale[step - 2]()
                precondition(controls[3 - step].isEnabled && pending.isEmpty)
            }
        }
        let retired = stale[0]
        precondition(host.updateSnapshot(Data()))
        precondition(switches(host.root).isEmpty && previous.allSatisfy { $0.window == nil })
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
                try await StartupHost().run()
                print("PASS AppKit Startup switches, scoped changes, stale actions and retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
