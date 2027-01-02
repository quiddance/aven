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

    private func verifyFace(_ tile: NSButton, text: String, favicon: Bool) async throws {
        let images = controls(tile, NSImageView.self)
        precondition(images.count == (favicon ? 1 : 0))
        if let view = images.first {
            try await wait {
                view.image != nil && !self.controls(tile, NSTextField.self).contains { $0.stringValue == "\u{F0F0}" }
            }
            guard visible(view), view.bounds.size == CGSize(width: 24, height: 24),
                let bitmap = view.image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                bitmap.width == 1, bitmap.height == 1,
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let sample = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                let bytes = sample.data?.assumingMemoryBound(to: UInt8.self)
            else { fatalError("Missing decoded Essential favicon") }
            // Compare in the decoder's 8-bit sRGB format without a device color round trip.
            sample.setBlendMode(.copy)
            sample.draw(bitmap, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgba = withExtendedLifetime(sample) { Array(UnsafeBufferPointer(start: bytes, count: 4)) }
            precondition(rgba == [41, 109, 233, 255], "Unexpected decoded RGBA \(rgba)")
        }
        let labels = controls(tile, NSTextField.self).filter { !$0.stringValue.isEmpty }
        precondition(labels.count == 1 && visible(labels[0]) && labels[0].stringValue == text)
    }

    private func verify(_ count: Int) async throws -> (tiles: [NSButton], heading: CGFloat, width: CGFloat) {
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
        for (index, tile) in tiles.enumerated() {
            let favicon = index == (count == 5 ? 4 : 0)
            let text = favicon ? (count == 5 ? "10" : "3") : (index == 0 ? "\u{F0F0}" : "Site \(index + 1)")
            try await verifyFace(tile, text: text, favicon: favicon)
        }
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
        return (tiles, heading.minY, first.width)
    }

    private func regularRows(refreshed: Bool) -> [(button: NSButton, title: NSTextField)] {
        requireKey()
        let all = buttons()
        func row(_ title: String, _ name: String, active: Bool = false) -> (NSButton, NSTextField) {
            let matches = all.filter { $0.accessibilityLabel() == name }
            guard matches.count == 1, let button = matches.first, visible(button), button.isEnabled,
                button.visibleRect.contains(button.bounds)
            else { fatalError("Missing regular row: \(name)") }
            let labels = controls(button, NSTextField.self).filter { !$0.stringValue.isEmpty && visible($0) }
            guard labels.count == 2, let glyph = labels.first(where: { $0.stringValue == "\u{F0F0}" }),
                let text = labels.first(where: { $0.stringValue == title }),
                glyph.convert(glyph.bounds, to: button).maxX <= text.convert(text.bounds, to: button).minX
            else { fatalError("Expected just the leading globe and title for \(name)") }
            let expected = NSFont.systemFont(ofSize: 13, weight: active ? .medium : .regular)
            precondition(button.bounds.height == 37 && text.convert(text.bounds, to: button).minX == 37)
            // AppKit resolves the system font alias when applying its descriptor.
            // Compare the resolved face and weight, including the displayed text.
            guard let expectedFace = NSFont(descriptor: expected.fontDescriptor, size: 13),
                let applied = text.font,
                let displayed = text.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            else { fatalError("Missing regular tab font") }
            for font in [applied, displayed] {
                precondition(font.pointSize == 13 && font.fontName == expectedFace.fontName)
                precondition(NSFontManager.shared.weight(of: font) == NSFontManager.shared.weight(of: expected))
            }
            return (button, text)
        }
        return [
            row("Notes", refreshed ? "Notes" : "Notes, Active", active: !refreshed),
            refreshed
                ? row("Updated", "Updated, Active, in tab selection", active: true)
                : row("Inbox", "Inbox, In tab selection"),
            row("Tasks", "Tasks, In tab selection"),
        ]
    }

    private func exercise(_ host: EidosHost) async throws {
        send("initial", to: host)
        let original = try await verify(5)
        let stale = queued(original.tiles[4])
        original.tiles[4].performClick(nil)
        try await expect("activate:5")
        send("shrink", to: host)
        let reduced = try await verify(2)
        precondition(original.tiles[0] === reduced.tiles[0] && original.tiles[1] === reduced.tiles[1])
        precondition(reduced.heading < original.heading && reduced.width > original.width)
        stale()
        try await Task.sleep(for: .milliseconds(100))
        send("tabs", to: host)
        let rows = regularRows(refreshed: false)
        rows[1].button.performClick(nil)
        try await expect("activate:inbox")
        send("refresh", to: host)
        let updated = regularRows(refreshed: true)
        precondition(rows.elementsEqual(updated, by: { $0.button === $1.button && $0.title === $1.title }))
        updated[0].button.performClick(nil)
        try await expect("activate:notes")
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
