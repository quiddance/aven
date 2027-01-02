import AppKit
import AvenKit
import CoreText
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

    enum Sample { case playback, reveal, rows, empty }

    static func mount(_ sample: Sample) -> EidosHost {
        let library = sample == .rows || sample == .empty
        let registry = EidosNativeRegistry()
        var keys = ["play.fill", "pause.fill"]
        if sample == .reveal { keys.append("magnifyingglass") }
        if library { keys += ["line.3.horizontal.decrease.circle", "arrow.down.circle"] }
        for key in keys {
            precondition(AvenIconCatalog.commands(for: key)?.isEmpty == false, "Missing Aven template")
            let arrow = key == "arrow.down.circle"
            let wideFilter = sample == .rows && key == "line.3.horizontal.decrease.circle"
            let size: CGFloat = arrow ? 48 : (wideFilter ? 14 : 16)
            registry.registerTemplateImage(key, image: AvenIcon.image(key, size: size, bold: arrow))
            precondition(registry.hasTemplateImage(key))
        }
        let app = Data(window.utf8).withUnsafeBytes { buffer in
            let owner = EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count)
            switch sample {
            case .playback: return aven_download_probe_create(owner, 1)
            case .reveal: return aven_download_reveal_probe_create(owner, 1)
            case .rows: return aven_download_filter_probe_create(owner, 1)
            case .empty: return aven_download_empty_probe_create(owner, 1)
            }
        }
        guard let app else { fatalError("Download factory failed") }
        let host = EidosHost(application: app, registry: registry)
        host.lifecycle(0)
        host.resize(CGSize(width: library ? 420 : 360, height: 400))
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
        let host = mount(reveal ? .reveal : .playback)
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

    static func template(_ view: NSImageView, _ key: String, size: CGFloat, bold: Bool = false) {
        guard let image = view.image, let expected = AvenIcon.image(key, size: size, bold: bold).tiffRepresentation
        else {
            fatalError("Missing Library image")
        }
        precondition(!view.isAccessibilityElement() && !view.isHiddenOrHasHiddenAncestor && !view.bounds.isEmpty)
        precondition(image.isTemplate && image.tiffRepresentation == expected, "Unexpected Library template")
    }

    static func exerciseLibrary(empty: Bool) {
        let host = mount(empty ? .empty : .rows)
        let root = host.root
        host.onIntent = { _ in fatalError("Unexpected Library intent") }
        var editor: NSTextField?
        var filter: NSButton?
        for state in empty ? ["empty"] : ["rows", "matches"] {
            precondition(host.updateSnapshot(Data(state.utf8)))
            let fields = controls(root, NSTextField.self)
            let inputs = fields.filter(\.isEditable)
            guard inputs.count == 1, let input = inputs.first, input.isEnabled,
                input.accessibilityLabel() == "Search Downloads…", input.stringValue == (empty ? "" : "Example"),
                (input.placeholderAttributedString?.string ?? input.placeholderString) == "Search Downloads…"
            else { fatalError("Wrong Library search") }
            let buttons = controls(root, NSButton.self)
            guard buttons.count == (empty ? 1 : 2),
                let button = buttons.first(where: { $0.accessibilityLabel() == "Filter Downloads" }),
                button.toolTip == "Filter Downloads",
                controls(button, NSTextField.self).map(\.stringValue) == (empty ? [] : ["Filter"]),
                !empty || button.bounds.width == 36
            else { fatalError("Wrong Library filter") }
            precondition(buttons.allSatisfy { $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty })
            if let editor { precondition(input === editor && button === filter, "Header replaced") }
            editor = input
            filter = button
            let icons = controls(root, NSImageView.self)
            guard icons.count == (state == "rows" ? 1 : 2),
                let glyph = icons.first(where: { $0.isDescendant(of: button) })
            else { fatalError("Missing Library filter icon") }
            template(glyph, "line.3.horizontal.decrease.circle", size: empty ? 16 : 14)
            if state != "rows" {
                guard let arrow = icons.first(where: { !$0.isDescendant(of: button) }) else {
                    fatalError("Missing empty icon")
                }
                template(arrow, "arrow.down.circle", size: 48, bold: true)
            }
            if !empty {
                guard let clear = buttons.first(where: { $0.accessibilityLabel() == "Clear Search" }),
                    clear.toolTip == "Clear Search",
                    controls(clear, NSTextField.self).map(\.stringValue) == ["\u{F1F1}"]
                else { fatalError("Wrong Clear Search button") }
            }
            precondition(fields.allSatisfy { !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty })
            let labels = fields.filter { field in
                !field.isEditable && !buttons.contains(where: { field.isDescendant(of: $0) })
            }
            guard let search = labels.first, search.stringValue == "\u{F132}",
                search.font?.familyName == "Aven Interface Icons"
            else { fatalError("Wrong Library search glyph") }
            let expected =
                state == "rows"
                ? ["Today", "Example.txt", "Completed"]
                : (empty
                    ? ["No Downloads Yet", "Your downloaded files will appear here."]
                    : ["No Matches", "Try another name, source, or filter."])
            let results = Array(labels.dropFirst())
            precondition(results.map(\.stringValue) == expected, "Unexpected Library results")
            let first = results[0].convert(results[0].bounds, to: root)
            let next = results[1].convert(results[1].bounds, to: root)
            precondition(root.isFlipped ? first.maxY <= next.minY : next.maxY <= first.minY, "Wrong result order")
        }
        precondition(host.updateSnapshot(Data()))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        precondition(controls(root, NSButton.self).isEmpty && controls(root, NSTextField.self).isEmpty)
        precondition(controls(root, NSImageView.self).isEmpty && editor?.superview == nil && filter?.superview == nil)
        precondition(editor?.delegate == nil && editor?.target == nil && filter?.target == nil && filter?.action == nil)
        precondition(host.close() == nil && !host.updateSnapshot(Data("rows".utf8)))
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
        let icons = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("AvenIcons.ttf")
        precondition(CTFontManagerRegisterFontsForURL(icons as CFURL, .process, nil), "Missing AvenIcons.ttf")
        defer { CTFontManagerUnregisterFontsForURL(icons as CFURL, .process, nil) }
        exerciseLibrary(empty: false)
        exerciseLibrary(empty: true)
        print("PASS Downloads AppKit Library filter, day, empty states and clear")
        print("PASS Downloads AppKit compact Reveal, scoped delivery and clear")
        print("PASS Downloads AppKit rows, playback, deferred resume and clear")
    }
}
