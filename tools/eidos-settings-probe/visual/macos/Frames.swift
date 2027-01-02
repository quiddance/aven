import AppKit
import CryptoKit
#if PRESETS
    import AvenCore
#endif

enum Issue: Error {
    case resources, environment, activation, state, image
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func record(_ value: [String: Any], to url: URL) throws {
    let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted])
    try bytes.write(to: url, options: .withoutOverwriting)
}

@MainActor
struct Frame {
    let dark: Bool
    let width: Int
    let index: Int

    #if PRESETS
        static let widths = [412, 360]
        static let journey = "settings-presets"
        var size: CGSize { CGSize(width: CGFloat(width), height: 230) }
        var state: String { index == 0 ? "circle" : "person" }
        var preset: Int { index == 0 ? 0 : 32 }
        var selection: String { "preset-\(preset)" }
    #else
        static let widths = [560, 460]
        static let journey = "settings-profiles"
        var size: CGSize { CGSize(width: CGFloat(width), height: 112) }
        var state: String { index == 0 ? "work" : "personal" }
        var selection: String { "profile-\(index)" }
    #endif
    var theme: String { dark ? "dark" : "light" }
    var id: String { "\(theme)-\(width)-\(state)" }
    var appearance: NSAppearance.Name { dark ? .darkAqua : .aqua }

    static var plan: [Frame] {
        var frames: [Frame] = []
        for dark in [false, true] {
            for width in widths {
                for index in 0...1 {
                    frames.append(Frame(dark: dark, width: width, index: index))
                }
            }
        }
        return frames
    }

    func metadata(scale: CGFloat) throws -> [String: Any] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let workspace = NSWorkspace.shared
        guard scale > 0, (100 * scale).rounded() == 100 * scale else { throw Issue.environment }
        return [
            "id": id, "journey": Self.journey, "input": "mount-\(index)", "state": state,
            "os": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", "theme": theme,
            "contrast": workspace.accessibilityDisplayShouldIncreaseContrast ? "high" : "normal",
            "motion": workspace.accessibilityDisplayShouldReduceMotion ? "reduced" : "normal",
            "scale_percent": Int(100 * scale), "locale": Locale.current.identifier(.bcp47),
            "width": Int(size.width * scale), "height": Int(size.height * scale),
            "format": "rgba", "renderer": "native", "capture_api": "cacheDisplay",
            "color_space": "srgb", "alpha": "straight", "focus": "window", "selection": selection,
            "clock": "mount-plus-250ms",
        ]
    }

    static func requirements(to file: URL) throws {
        guard let scale = NSScreen.main?.backingScaleFactor else { throw Issue.environment }
        try record(["platform": "macos", "frames": try plan.map { try $0.metadata(scale: scale) }], to: file)
    }

    #if PRESETS
        private func verifyPreset(_ root: NSView, window: NSWindow) throws {
            let expected = SpaceSymbols.presets[preset].name
            func reject(_ reason: String) throws -> Never {
                FileHandle.standardError.write(Data("Preset \(id) expected \(expected): \(reason)\n".utf8))
                throw Issue.state
            }
            func descendants<T: NSView>(_ parent: NSView, _ type: T.Type) -> [T] {
                parent.subviews.flatMap { child -> [T] in
                    if let match = child as? T { return [match] }
                    return descendants(child, type)
                }
            }
            let tile: CGRect
            let clip: CGRect
            #if REFERENCE
                var visited = Set<ObjectIdentifier>()
                var buttons: [NSAccessibilityProtocol] = []
                var scrolls: [CGRect] = []
                func inspect(_ node: AnyObject) {
                    guard visited.insert(ObjectIdentifier(node)).inserted, let ax = node as? NSAccessibilityProtocol
                    else { return }
                    if ax.accessibilityRole() == .button { buttons.append(ax) }
                    if ax.accessibilityRole() == .scrollArea { scrolls.append(ax.accessibilityFrame()) }
                    for child in NSAccessibility.unignoredChildren(from: ax.accessibilityChildren() ?? []) {
                        inspect(child as AnyObject)
                    }
                }
                inspect(root)
                let selected = buttons.filter { $0.isAccessibilitySelected() }
                let matches = buttons.filter {
                    $0.accessibilityLabel() == expected || $0.accessibilityTitle() == expected
                }
                guard selected.count == 1, let button = selected.first, matches.count == 1,
                    matches.first === button, button.isAccessibilityEnabled()
                else {
                    try reject(
                        "SwiftUI buttons \(buttons.count), matching \(matches.count), selected \(selected.count)")
                }
                tile = window.convertFromScreen(button.accessibilityFrame())
                let native = descendants(root, NSScrollView.self)
                if native.count == 1, let viewport = native.first?.contentView {
                    clip = viewport.convert(viewport.visibleRect, to: nil)
                } else if scrolls.count == 1, let viewport = scrolls.first {
                    clip = window.convertFromScreen(viewport)
                } else {
                    try reject("SwiftUI scroll areas \(scrolls.count), AppKit scroll views \(native.count)")
                }
            #else
                let buttons = descendants(root, NSButton.self)
                let selected = buttons.filter { $0.isAccessibilitySelected() }
                let matches = buttons.filter { $0.accessibilityLabel() == expected }
                guard selected.count == 1, let button = selected.first, matches.count == 1, matches.first === button,
                    button.window === window, !button.isHiddenOrHasHiddenAncestor, button.isEnabled,
                    let viewport = button.enclosingScrollView?.contentView
                else {
                    try reject("Eidos buttons \(buttons.count), matching \(matches.count), selected \(selected.count)")
                }
                tile = button.convert(button.bounds, to: nil)
                clip = viewport.convert(viewport.visibleRect, to: nil)
                guard button.visibleRect.contains(button.bounds) else {
                    try reject("Eidos visible \(button.visibleRect), bounds \(button.bounds)")
                }
            #endif
            let visible = root.convert(root.visibleRect, to: nil).intersection(clip)
            guard tile.width > 0, tile.height >= 34, visible.contains(tile) else {
                try reject("tile \(tile), visible scroll area \(visible)")
            }
        }
    #endif

    func capture(_ root: NSView, window: NSWindow, dest: URL) throws -> [String: Any] {
        func verify() throws {
            guard NSApp.isActive, window.isKeyWindow, NSApp.keyWindow === window, window.isVisible,
                window.firstResponder === window, root.window === window, root.bounds.size == size,
                root.visibleRect.contains(root.bounds),
                root.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance
            else { throw Issue.environment }
            #if PRESETS
                try verifyPreset(root, window: window)
            #endif
        }
        try verify()
        let scale = window.backingScaleFactor
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds),
            CGFloat(bitmap.pixelsWide) == size.width * scale, CGFloat(bitmap.pixelsHigh) == size.height * scale
        else { throw Issue.image }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try verify()
        var bytes = Data(capacity: bitmap.pixelsWide * bitmap.pixelsHigh * 4)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { throw Issue.image }
                for channel in [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent] {
                    bytes.append(UInt8((min(1, max(0, channel)) * 255).rounded()))
                }
            }
        }
        try bytes.write(to: dest.appendingPathComponent(id + ".raw"), options: .withoutOverwriting)
        var row = try metadata(scale: scale)
        row["sha256"] = sha256(bytes)
        return row
    }
}
