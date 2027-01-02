import AppKit
import EidosHost

/// Disposable guest only. Verify synthetic Settings heading reveals without physical input.
@main
@MainActor
private final class RevealHost {
    private let owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    private let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 480, height: 300))
    private var edits = 0

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-reveal"],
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

    private func checkFocus() {
        requireKey()
        precondition(window.firstResponder === pane && edits == 0, "Lost pane focus or received preference edit")
    }

    private func headings(_ scroll: NSScrollView, second: Bool) -> [NSTextField] {
        guard let document = scroll.documentView, document.isFlipped,
            scroll.window === window, !scroll.isHiddenOrHasHiddenAncestor, !scroll.visibleRect.isEmpty
        else { fatalError("Missing scroll document") }
        let fields = controls(document, NSTextField.self)
        let titles = ["Startup", "Tab switcher"].map { title -> NSTextField in
            let labels = fields.filter { $0.stringValue == title }
            guard labels.count == 1, let label = labels.first, label.window === window,
                !label.isHiddenOrHasHiddenAncestor, !label.bounds.isEmpty
            else { fatalError("Missing heading: " + title) }
            if #available(macOS 26, *) {
                precondition(
                    label.accessibilityRole() == .headingRole && label.cell?.accessibilityRole() == .headingRole)
            }
            return label
        }
        let switches = controls(document, NSSwitch.self)
        let menus = controls(document, NSPopUpButton.self)
        precondition(switches.count == 2 && menus.count == 3)
        precondition(switches.map(\.state) == [second ? .off : .on, .on])
        precondition(menus.map(\.indexOfSelectedItem) == [second ? 1 : 0, 1, 1])
        return titles
    }

    private func verify(_ titles: [NSTextField], in scroll: NSScrollView, atTop: Bool) {
        checkFocus()
        let clip = scroll.contentView
        let target = titles[atTop ? 0 : 1]
        let other = titles[atTop ? 1 : 0]
        print("Heading", target.stringValue, "clip", clip.bounds, "target", target.convert(target.bounds, to: clip))
        print(
            "Visible", target.visibleRect, "bounds", target.bounds, "document", scroll.documentVisibleRect, "scroll",
            scroll.bounds, "insets", scroll.contentInsets)
        fflush(stdout)
        precondition((clip.bounds.minY == 0) == atTop, "Unexpected scroll position")
        precondition(clip.bounds.contains(target.convert(target.bounds, to: clip)), "Partial heading")
        precondition(target.visibleRect.contains(target.bounds), "Clipped heading")
        precondition(!clip.bounds.intersects(other.convert(other.bounds, to: clip)), "Unexpected other heading")
    }

    private func exercise() async throws {
        requireKey()
        let pointer = Data(owner.utf8).withUnsafeBytes { first in
            Data(session.utf8).withUnsafeBytes { second in
                aven_reveal_probe_create(
                    EidosBytes(data: first.bindMemory(to: UInt8.self).baseAddress, len: first.count),
                    EidosBytes(data: second.bindMemory(to: UInt8.self).baseAddress, len: second.count))
            }
        }
        guard let pointer else { fatalError("Missing reveal factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] _ in self?.edits += 1 }
        host.lifecycle(0)
        host.resize(CGSize(width: 480, height: 300))
        window.contentView?.addSubview(host.root)
        precondition(window.makeFirstResponder(pane))
        let scrolls = controls(host.root, NSScrollView.self)
        guard scrolls.count == 1, let scroll = scrolls.first else { fatalError("Missing ordinary scroll") }
        func empty() {
            checkFocus()
            precondition(controls(host.root, NSSwitch.self).isEmpty && controls(host.root, NSPopUpButton.self).isEmpty)
            precondition(controls(host.root, NSTextField.self).isEmpty)
        }
        empty()
        var prior: [NSTextField] = []
        for step in 1...6 {
            checkFocus()
            precondition(host.updateSnapshot(Data(String(step).utf8)))
            checkFocus()
            try await Task.sleep(for: .milliseconds(100))
            precondition(controls(host.root, NSScrollView.self) == [scroll])
            let titles = headings(scroll, second: step >= 4)
            if step == 4 {
                precondition(prior.allSatisfy { $0.window == nil }, "Old heading still attached")
            } else if step > 1 {
                precondition(titles == prior, "Unexpected heading replacement")
            }
            prior = titles
            verify(titles, in: scroll, atTop: step != 2 && step != 5)
            if step == 2 {
                let clip = scroll.contentView
                clip.scroll(to: .zero)
                scroll.reflectScrolledClipView(clip)
                verify(titles, in: scroll, atTop: true)
            }
        }
        precondition(host.updateSnapshot(Data()))
        precondition(prior.allSatisfy { $0.window == nil })
        empty()
        precondition(host.close() == nil)
        host.root.removeFromSuperview()
        try await Task.sleep(for: .milliseconds(100))
        checkFocus()
    }

    private func run() async throws {
        Self.requireGuest()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.autorecalculatesKeyViewLoop = false
        window.contentView = pane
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
                try await RevealHost().run()
                print("PASS AppKit heading reveal, focus, consumed and stale requests, retirement")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
