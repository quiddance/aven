import AppKit
import CoreText
import EidosHost

/// Guest-only checks of the shared sidebar with synthetic Essentials.
@main
@MainActor
private final class EssentialsHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 304, height: 320), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 304, height: 320))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-essentials"],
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
        precondition(pending == [Data(marker.utf8)], "Unexpected essentials event")
        pending.removeAll()
    }

    private func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child -> [T] in
            if let control = child as? T { return [control] }
            return controls(child, type)
        }
    }

    private func buttons() -> [NSButton] { controls(pane, NSButton.self) }

    private func visible(_ view: NSView) -> Bool {
        view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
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
            precondition(self.pending.isEmpty)
        }
    }

    private func send(_ step: String, to host: EidosHost) {
        requireKey()
        precondition(pending.isEmpty && host.updateSnapshot(Data(step.utf8)), "Rejected Essentials step")
        pane.layoutSubtreeIfNeeded()
    }

    private func verify(_ count: Int) -> (last: NSButton, heading: CGFloat, width: CGFloat) {
        requireKey()
        let all = buttons()
        func button(_ name: String) -> NSButton {
            let matches = all.filter { $0.accessibilityLabel() == name }
            guard matches.count == 1, let view = matches.first, visible(view), view.isEnabled
            else { fatalError("Missing or ambiguous control: \(name)") }
            return view
        }
        func frame(_ view: NSButton) -> CGRect {
            var rect = view.convert(view.bounds, to: pane)
            if !pane.isFlipped { rect.origin.y = pane.bounds.height - rect.maxY }
            return rect
        }
        precondition(all.filter { $0.accessibilityLabel()?.hasPrefix("Essential ") == true }.count == count)
        let tiles = (1...count).map { button("Essential Site \($0)") }
        let boxes = tiles.map { frame($0) }
        let first = boxes[0]
        for i in 1..<min(count, 4) {
            precondition(boxes[i].minY == first.minY && boxes[i].minX > boxes[i - 1].maxX)
        }
        if count == 5 {
            precondition(boxes[4].minX == first.minX && boxes[4].minY > first.maxY)
        }
        let heading = frame(button("Work"))
        precondition(boxes.allSatisfy { $0.maxY <= heading.minY })
        precondition(heading.maxY <= frame(button("Pinned")).minY)
        return (tiles[count - 1], heading.minY, first.width)
    }

    private func exercise(_ host: EidosHost) async throws {
        send("initial", to: host)
        let original = verify(5)
        let stale = queued(original.last)
        original.last.performClick(nil)
        try await expect("activate:5")
        send("shrink", to: host)
        let reduced = verify(2)
        precondition(reduced.heading < original.heading && reduced.width > original.width)
        stale()
        try await Task.sleep(for: .milliseconds(100))
        send("close", to: host)
        precondition(buttons().isEmpty)
        precondition(host.close() == nil && !host.updateSnapshot(Data("initial".utf8)) && pending.isEmpty)
    }

    private func run() async throws {
        Self.requireGuest()
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let icons = directory.appendingPathComponent("AvenIcons.ttf")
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
        guard let pointer = aven_essentials_probe_create(1) else { fatalError("Missing Essentials factory") }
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
                try await EssentialsHost().run()
                print("PASS AppKit Essentials")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
