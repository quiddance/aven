import AppKit
import AvenKit
import EidosHost

// A windowless synthetic panel. No browser, file access actions or download service.
@main
@MainActor
enum DownloadHost {
    static let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"

    static func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            if let item = child as? T { return [item] }
            return controls(child, type)
        }
    }

    static func mount(reveal: Bool) -> EidosHost {
        let registry = EidosNativeRegistry()
        let keys = ["play.fill", "pause.fill"] + (reveal ? ["magnifyingglass"] : [])
        for key in keys {
            precondition(AvenIconCatalog.commands(for: key)?.isEmpty == false, "Missing Aven template")
            registry.registerTemplateImage(key, image: AvenIcon.image(key, size: 16))
            precondition(registry.hasTemplateImage(key))
        }
        let app = Data(window.utf8).withUnsafeBytes { buffer in
            let owner = EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count)
            return reveal ? aven_download_reveal_probe_create(owner, 1) : aven_download_probe_create(owner, 1)
        }
        guard let app else { fatalError("Download factory failed") }
        let host = EidosHost(application: app, registry: registry)
        host.lifecycle(0)
        host.resize(CGSize(width: 360, height: 400))
        return host
    }

    static func playback(_ root: NSView) -> NSButton {
        let text = controls(root, NSTextField.self)
        precondition(
            text.map(\.stringValue) == [
                "Interrupted.zip", "Interrupted", "Blocked.zip", "Blocked by Chromium’s download protection",
                "Done.txt", "Document",
            ], "Unexpected synthetic download rows")
        let buttons = controls(root, NSButton.self)
        guard buttons.count == 1, let button = buttons.first else { fatalError("Expected only playback") }
        precondition(button.isEnabled && button.accessibilityLabel() == "Pause Download" && button.toolTip == "Pause")
        guard let row = text[0].superview?.superview else { fatalError("Missing interrupted row") }
        precondition(button.isDescendant(of: row) && !text[2].isDescendant(of: row) && !text[4].isDescendant(of: row))
        let icons = controls(button, NSImageView.self)
        guard icons.count == 1, let icon = icons.first, let image = icon.image,
            let play = AvenIcon.image("play.fill", size: 16).tiffRepresentation
        else { fatalError("Missing play icon") }
        precondition(!icon.isAccessibilityElement() && image.isTemplate && image.tiffRepresentation == play)
        return button
    }

    static func revealButton(_ root: NSView) -> NSButton {
        let text = controls(root, NSTextField.self)
        precondition(text.map(\.stringValue) == ["Row 0", "Completed"], "Unexpected compact row")
        let buttons = controls(root, NSButton.self)
        guard buttons.count == 1, let button = buttons.first, let row = text[0].superview?.superview,
            text[1].isDescendant(of: row), button.isDescendant(of: row)
        else { fatalError("Expected only the compact Reveal button") }
        precondition(
            button.isEnabled && !button.isHiddenOrHasHiddenAncestor
                && button.accessibilityLabel() == "Show Row 0 in Finder" && button.toolTip == "Show in Finder")
        let icons = controls(button, NSImageView.self)
        guard icons.count == 1, let icon = icons.first, let image = icon.image,
            let reveal = AvenIcon.image("magnifyingglass", size: 16).tiffRepresentation
        else { fatalError("Missing Reveal icon") }
        precondition(!icon.isAccessibilityElement() && image.isTemplate && image.tiffRepresentation == reveal)
        return button
    }

    static func exercise(_ frame: Data, reveal: Bool, expected: String) {
        let host = mount(reveal: reveal)
        var emitted: [Data] = []
        host.onIntent = { emitted.append($0) }
        precondition(host.updateSnapshot(frame))
        let button = reveal ? revealButton(host.root) : playback(host.root)
        button.performClick(nil)
        precondition(emitted.isEmpty && !button.isEnabled, "Expected one deferred decision")
        button.performClick(nil)
        precondition(emitted.isEmpty)
        precondition(host.updateSnapshot(Data()) && emitted.isEmpty)
        precondition(controls(host.root, NSButton.self).isEmpty && controls(host.root, NSTextField.self).isEmpty)
        precondition(button.superview == nil && button.target == nil && button.action == nil)
        button.performClick(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        precondition(emitted == [Data(expected.utf8)], "Incorrect scoped decision")
        precondition(host.close() == nil && !host.updateSnapshot(frame))
    }

    static func main() throws {
        precondition(CommandLine.arguments.count == 2)
        let lines = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(
            whereSeparator: \.isNewline)
        precondition(lines.count == 2)
        let frame = Data(lines[1].utf8)
        _ = NSApplication.shared
        exercise(
            frame, reveal: false,
            expected: "1|\(window)|AAAAAAAA-BBBB-CCCC-DDDD-000000000012|AAAAAAAA-BBBB-CCCC-DDDD-000000000031|resume")
        exercise(
            Data("reveal".utf8), reveal: true,
            expected: "1|\(window)|AAAAAAAA-BBBB-CCCC-DDDD-000000000011|AAAAAAAA-BBBB-CCCC-DDDD-000000000050|reveal")
        print("PASS Downloads AppKit compact Reveal, scoped delivery and clear")
        print("PASS Downloads AppKit rows, playback, deferred resume and clear")
    }
}
