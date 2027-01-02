import AppKit
import CoreText
import EidosHost

@_silgen_name("aven_find_presented_create") private func makePresentation() -> OpaquePointer?

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("Find candidate: \(message)\n".utf8))
    exit(1)
}

// Sample an opaque panel behind the transparent Eidos root, without styling its controls.
private final class Panel: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

@main @MainActor
private struct FindCandidate {
    static func main() {
        guard CommandLine.arguments.dropFirst() == ["--guest-candidate"] else {
            fail("requires --guest-candidate in the isolated guest")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task {
            do {
                let data = try await collect()
                FileHandle.standardOutput.write(data)
                exit(0)
            } catch {
                fail("geometry collection failed")
            }
        }
        app.run()
    }

    static func collect() async throws -> Data {
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let font = folder.appendingPathComponent("AvenIcons.ttf") as CFURL
        guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("LICENSE").path),
            CTFontManagerRegisterFontsForURL(font, .process, nil)
        else { fail("missing license or font") }
        defer { CTFontManagerUnregisterFontsForURL(font, .process, nil) }

        #if AVEN_FIND_APPLE_TEMPLATES
            NSApp.appearance = NSAppearance(named: .aqua)
            let registry = try FindTemplates.registry()
        #else
            let registry = EidosNativeRegistry()
        #endif
        guard let surface = makePresentation() else { fail("surface creation") }
        let host = EidosHost(application: surface, registry: registry)
        host.onIntent = { _ in fail("unexpected intent") }
        let root = host.root
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 40), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let panel = Panel(frame: window.contentLayoutRect)
        window.contentView = panel
        panel.addSubview(root)
        host.lifecycle(0)
        host.resize(panel.bounds.size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        func waitFor(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while !ready() {
                guard ContinuousClock.now < deadline else { fail("timeout waiting for active editor or layout") }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        func control(_ role: String) -> NSView {
            let matches = descendants(root).filter { $0.accessibilityIdentifier() == "find." + role }
            guard matches.count == 1, let view = matches.first, !view.isHiddenOrHasHiddenAncestor else {
                fail("missing or duplicate " + role)
            }
            return view
        }
        // Control and editor rectangles use the panel's top left in logical points.
        func box(_ rect: NSRect, caret: Bool = false) -> [CGFloat] {
            guard rect.height > 0, rect.width > 0 || (caret && rect.width == 0) else { fail("empty native frame") }
            return [
                rect.minX - root.bounds.minX,
                root.isFlipped ? rect.minY - root.bounds.minY : root.bounds.maxY - rect.maxY, rect.width, rect.height,
            ]
        }

        try await waitFor { NSApp.isActive && window.isKeyWindow }
        let sample = "A🔎日本語"
        var state: [String: Any] = [
            "replace_query": sample, "count": "1 of 2", "spoken_count": "Match 1 of 2", "previous": true, "next": true,
            "close": true,
        ]
        guard host.updateSnapshot(try JSONSerialization.data(withJSONObject: state)) else { fail("snapshot") }
        var rows = [[String: Any]]()
        for width: CGFloat in [360, 276] {
            let size = CGSize(width: width, height: 40)
            window.setContentSize(size)
            host.resize(size)
            guard window.makeFirstResponder(nil) else { fail("cannot clear selection for sampling") }
            try await waitFor { root.bounds.size == size && panel.bounds.size == size }
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            guard let field = control("query") as? NSTextField, field.currentEditor() == nil,
                field.stringValue == sample,
                (control("count") as? NSTextField)?.stringValue == "1 of 2"
            else { fail("unexpected field or count") }
            #if AVEN_FIND_APPLE_TEMPLATES
                guard root.frame == panel.bounds else { fail("unexpected panel geometry") }
                guard FindTemplates.isDecorativeMagnifier(control("magnifier")) else {
                    fail("unexpected magnifier at width \(width), root \(root.frame)")
                }
                for action in FindTemplates.actions {
                    guard let button = control(action.key) as? NSButton,
                        button.accessibilityLabel() == action.label, button.isEnabled, button.isAccessibilityEnabled(),
                        let glyph = descendants(button).compactMap({ $0 as? NSImageView }).first,
                        !glyph.isAccessibilityElement(), glyph.image?.isTemplate == true,
                        glyph.image?.size == CGSize(width: 16, height: 16)
                    else { fail("unexpected template button " + action.key) }
                }
            #endif
            var row: [String: Any] = ["width": width, "scale": window.backingScaleFactor]
            for role in ["query", "magnifier", "count", "previous", "next", "close"] {
                let view = control(role)
                row[role] = box(view.convert(view.bounds, to: root))
                let ax = view.accessibilityFrame()
                if view.isAccessibilityElement(), !ax.isEmpty {
                    row[role + "AX"] = box(root.convert(window.convertFromScreen(ax), from: nil))
                }
            }
            for (role, ink) in try findInk(panel, panel: panel.bounds) { row[role] = ink }
            state["select_all"] = true
            state["replace_query"] = nil
            guard host.updateSnapshot(try JSONSerialization.data(withJSONObject: state)) else { fail("focus query") }
            let full = NSRange(location: 0, length: sample.utf16.count)
            try await waitFor { field.currentEditor()?.selectedRange == full }
            guard let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor,
                editor.string == sample
            else { fail("editor ownership") }
            row["selection"] = [editor.selectedRange().location, editor.selectedRange().length]
            row["editor"] = box(editor.convert(editor.bounds, to: root))
            let start = NSRange(location: 0, length: 0)
            editor.setSelectedRange(start)
            window.displayIfNeeded()
            let screen = editor.firstRect(forCharacterRange: start, actualRange: nil)
            row["caret"] = box(root.convert(window.convertFromScreen(screen), from: nil), caret: true)
            rows.append(row)
        }
        guard host.close() == nil else { fail("surface teardown") }
        window.close()
        return try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
    }
}
