import AppKit
import AvenKit
import SwiftUI

private let sample = "A🔎日本語"

private enum Variant: String, CaseIterable {
    case original, image, labelImage, dynamicImage, field, fontOnly, colorOnly, matched

    var nativeImage: Bool { self == .image || self == .labelImage || self == .dynamicImage }
    var nativeField: Bool { self != .original && !nativeImage }
    @MainActor var tint: NSColor {
        if self == .image { return NSColor(Color.primary.opacity(0.8)) }
        let label = NSColor.labelColor
        func resolved() -> NSColor { label.withAlphaComponent(label.alphaComponent * 0.8) }
        if self == .dynamicImage {
            return NSColor(name: nil) { appearance in
                var result = label
                appearance.performAsCurrentDrawingAppearance {
                    result = resolved()
                }
                return result
            }
        }
        return resolved()
    }
}

private struct Reference {
    let font: NSFont
    let ink: NSColor
    let selection: [NSAttributedString.Key: Any]
}

private struct Magnifier: NSViewRepresentable {
    let tint: NSColor
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView(image: AvenIcon.image("magnifyingglass", size: 16))
        view.contentTintColor = tint
        return view
    }
    func updateNSView(_ view: NSImageView, context: Context) {}
}

private struct PlainField: NSViewRepresentable {
    let font: NSFont
    let ink: NSColor
    func makeNSView(context: Context) -> NSTextField {
        let view = NSTextField(string: sample)
        view.placeholderString = "Find in page"
        view.isBezeled = false
        view.isBordered = false
        view.drawsBackground = false
        view.focusRingType = .none
        view.font = font
        view.textColor = ink
        view.usesSingleLineMode = true
        return view
    }

    func updateNSView(_ view: NSTextField, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: nsView.intrinsicContentSize.height)
    }
}

private struct Panel: View {
    let variant: Variant
    let shadow: Bool
    let reference: Reference?
    let tint: NSColor
    var body: some View {
        let bar = HStack(spacing: 9) {
            if variant.nativeImage {
                Magnifier(tint: tint).frame(width: 16, height: 16)
            } else {
                Image(avenSymbol: "magnifyingglass").foregroundStyle(Color.primary.opacity(0.8))
            }
            if variant.nativeField, let reference {
                PlainField(
                    font: variant == .matched || variant == .fontOnly ? reference.font : .systemFont(ofSize: 13),
                    ink: variant == .matched || variant == .colorOnly ? reference.ink : .labelColor)
            } else {
                TextField("Find in page", text: .constant(sample)).textFieldStyle(.plain)
            }
            Text("1 of 2").font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color.primary).fixedSize()
            ForEach(["chevron.up", "chevron.down", "xmark"], id: \.self) {
                Image(avenSymbol: $0).frame(width: 24, height: 24)
            }
        }
        .font(.system(size: 13)).padding(.horizontal, 12)
        .frame(maxWidth: 360).frame(height: 40)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        if shadow { bar.shadow(color: .black.opacity(0.18), radius: 12, y: 4) } else { bar }
    }
}

@main
@MainActor
private enum NativeFind {
    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private static func capture(_ variant: Variant, dark: Bool, shadow: Bool, dest: URL, reference: Reference?)
        async throws -> Reference
    {
        guard (variant == .original) == (reference == nil) else { throw Issue.state }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        let tint = variant.tint
        let content = (dark ? Color.white : Color.black).frame(width: 300, height: 100)
            .overlay(alignment: .topTrailing) {
                Panel(variant: variant, shadow: shadow, reference: reference, tint: tint).padding(.horizontal, 12)
                    .padding(.top, 12)
            }
            .environment(\.colorScheme, dark ? .dark : .light)
        let root = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = root
        defer { window.close() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let deadline = ContinuousClock.now + .seconds(5)
        while !window.isKeyWindow || !NSApp.isActive {
            guard ContinuousClock.now < deadline else { throw Issue.activation }
            try await Task.sleep(for: .milliseconds(10))
        }
        root.layoutSubtreeIfNeeded()
        let views = descendants(root)
        let fields = views.compactMap { $0 as? NSTextField }.filter(\.isEditable)
        guard fields.count == 1, let field = fields.first, window.makeFirstResponder(field),
            let editor = field.currentEditor() as? NSTextView
        else { throw Issue.focus }
        let crop = CGRect(x: 12, y: root.isFlipped ? 12 : 48, width: 276, height: 40)
        func rect(_ view: NSView) -> CGRect {
            view.convert(view.bounds, to: root).offsetBy(dx: -crop.minX, dy: -crop.minY)
        }
        let mode = variant.rawValue + (shadow ? "-shadow" : "-flat")
        try await Task.sleep(for: .milliseconds(120))
        guard let font = field.font, let ink = field.textColor else { throw Issue.editor }
        let basis = Reference(font: font, ink: ink, selection: editor.selectedTextAttributes)
        let expected = reference ?? basis
        if variant.nativeField { editor.selectedTextAttributes = expected.selection }
        for state in ["matching", "selected", "unfocused"] {
            let range = NSRange(location: 0, length: state == "selected" ? sample.utf16.count : 0)
            editor.setSelectedRange(range)
            if state == "unfocused" && !window.makeFirstResponder(nil) { throw Issue.focus }
            let start = ContinuousClock.now
            try await Task.sleep(for: .milliseconds(120))
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            func verify() throws {
                guard NSApp.isActive, window.isKeyWindow, window.backingScaleFactor == 1,
                    window.effectiveAppearance.name == appearance?.name, field.window === window,
                    !field.isHiddenOrHasHiddenAncestor, field.stringValue == sample
                else { throw Issue.environment }
                guard rect(field) == CGRect(x: 35, y: 12, width: 89, height: 16), field.font == font,
                    field.textColor == ink
                else { throw Issue.state }
                if variant == .matched || !variant.nativeField {
                    guard font == expected.font, ink == expected.ink else { throw Issue.state }
                }
                if state == "unfocused" {
                    guard field.currentEditor() == nil, window.firstResponder === window else { throw Issue.focus }
                } else {
                    guard field.currentEditor() === editor, window.firstResponder === editor, editor.string == sample,
                        !editor.hasMarkedText(), editor.selectedRange() == range,
                        rect(editor) == rect(field), editor.textContainerOrigin == .zero,
                        editor.textContainer?.lineFragmentPadding == 2,
                        editor.font == font, editor.textColor == ink,
                        NSDictionary(dictionary: editor.selectedTextAttributes).isEqual(to: expected.selection)
                    else { throw Issue.editor }
                }
                if variant.nativeImage {
                    let images = views.compactMap { $0 as? NSImageView }
                    guard images.count == 1, let image = images.first,
                        image.image === AvenIcon.image("magnifyingglass", size: 16),
                        image.contentTintColor == tint,
                        rect(image) == CGRect(x: 12, y: 12, width: 16, height: 16)
                    else { throw Issue.image }
                }
            }
            try verify()
            if variant.nativeImage {
                appearance?.performAsCurrentDrawingAppearance {
                    log("tint " + mode + " " + String(describing: tint.usingColorSpace(.sRGB)))
                }
            }
            log(
                "field \(mode) \(state) \(rect(field)) font=\(field.font?.fontName ?? "-") size=\(field.font?.pointSize ?? -1) color=\(String(describing:field.textColor))"
            )
            if state != "unfocused" {
                log(
                    "editor \(rect(editor)) origin=\(editor.textContainerOrigin) padding=\(editor.textContainer?.lineFragmentPadding ?? -1) font=\(editor.font?.pointSize ?? -1) color=\(String(describing:editor.textColor))"
                )
            }
            _ = try Frame.capture(
                root, panel: crop, window: window, state: mode + "-" + state, dest: dest, trigger: start,
                retained: false)
            try verify()
        }
        return basis
    }

    static func main() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == "--guest-native-find", ["a", "b"].contains(args[2]),
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                for symbol in ["magnifyingglass", "chevron.up", "chevron.down", "xmark"] {
                    guard AvenIconCatalog.commands(for: symbol) != nil else { throw Issue.resources }
                }
                let dest = URL(fileURLWithPath: args[2], isDirectory: true)
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
                for dark in [false, true] {
                    for shadow in [true, false] {
                        var reference: Reference?
                        for variant in Variant.allCases {
                            let basis = try await capture(
                                variant, dark: dark, shadow: shadow, dest: dest, reference: reference)
                            if variant == .original { reference = basis }
                        }
                    }
                }
                exit(0)
            } catch {
                log("Rejected native diagnostic: " + String(describing: error as? Issue))
                exit(1)
            }
        }
        app.run()
    }
}
