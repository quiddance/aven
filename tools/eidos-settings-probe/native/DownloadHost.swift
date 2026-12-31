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

    static func mount() -> EidosHost {
        let registry = EidosNativeRegistry()
        for key in ["play.fill", "pause.fill"] {
            precondition(AvenIconCatalog.commands(for: key)?.isEmpty == false, "Missing Aven template")
            registry.registerTemplateImage(key, image: AvenIcon.image(key, size: 16))
            precondition(registry.hasTemplateImage(key))
        }
        let app = Data(window.utf8).withUnsafeBytes { buffer in
            aven_download_probe_create(
                EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count), 1)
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

    static func main() throws {
        precondition(CommandLine.arguments.count == 2)
        let lines = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(
            whereSeparator: \.isNewline)
        precondition(lines.count == 2)
        let frame = Data(lines[1].utf8)
        _ = NSApplication.shared
        let host = mount()
        var emitted: [Data] = []
        host.onIntent = { emitted.append($0) }
        precondition(host.updateSnapshot(frame))
        let button = playback(host.root)
        button.performClick(nil)
        precondition(emitted.isEmpty && !button.isEnabled, "Expected one deferred decision")
        button.performClick(nil)
        precondition(emitted.isEmpty)
        precondition(host.updateSnapshot(Data()) && emitted.isEmpty)
        precondition(controls(host.root, NSButton.self).isEmpty && controls(host.root, NSTextField.self).isEmpty)
        precondition(button.superview == nil && button.target == nil && button.action == nil)
        button.performClick(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        let token = "AAAAAAAA-BBBB-CCCC-DDDD-000000000012"
        let row = "AAAAAAAA-BBBB-CCCC-DDDD-000000000031"
        precondition(emitted == [Data("1|\(window)|\(token)|\(row)|resume".utf8)], "Incorrect scoped decision")
        precondition(host.close() == nil && !host.updateSnapshot(frame))
        print("PASS Downloads AppKit rows, playback, deferred resume and clear")
    }
}
