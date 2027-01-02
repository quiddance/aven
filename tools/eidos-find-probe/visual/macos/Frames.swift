import AppKit
import CryptoKit

enum Issue: Error {
    case arguments, resources, environment, activation, focus, state, editor, image, submission, template
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func record(_ value: [String: Any], to url: URL) throws {
    let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted])
    try bytes.write(to: url, options: .withoutOverwriting)
}

func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

@MainActor
struct Frame {
    let theme: String
    let width: Int
    let state: String
    let focus: String
    let selection: String

    var id: String { "\(theme)-\(width)-\(state)" }

    func metadata(scale: CGFloat, retained: Bool) throws -> [String: Any] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let workspace = NSWorkspace.shared
        guard scale > 0, (100 * scale).rounded() == 100 * scale else { throw Issue.environment }
        return [
            "id": id, "journey": retained ? "find-retained" : "find-panel",
            "input": (retained ? "snapshot-" : "mount-") + state, "state": state,
            "os": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", "theme": theme,
            "contrast": workspace.accessibilityDisplayShouldIncreaseContrast ? "high" : "normal",
            "motion": workspace.accessibilityDisplayShouldReduceMotion ? "reduced" : "normal",
            "scale_percent": Int(100 * scale), "locale": Locale.current.identifier(.bcp47),
            "width": Int(CGFloat(width) * scale), "height": Int(40 * scale),
            "format": "rgba", "renderer": "native", "capture_api": "cacheDisplay",
            "color_space": "srgb", "alpha": "straight", "focus": focus, "selection": selection,
            "clock": "selection-plus-120ms",
        ]
    }

    // Define required coverage independently of both collectors and their measured output.
    static func requirements(to url: URL, retained: Bool) throws {
        guard let scale = NSScreen.main?.backingScaleFactor else { throw Issue.environment }
        var frames = [[String: Any]]()
        for theme in ["light", "dark"] {
            for width in [360, 276] {
                let states =
                    retained
                    ? [
                        ("initial", "field", "caret-0"), ("short", "field", "caret-0"),
                        ("long", "field", "caret-0"), ("cleared", "field", "caret-0"),
                        ("no-match", "field", "caret-0"),
                    ]
                    : [
                        ("empty", "field", "caret-0"), ("matching", "field", "caret-0"),
                        ("absent", "field", "caret-0"), ("unfocused", "window", "none"),
                        ("selected", "field", "range-0-6"),
                    ]
                for (state, focus, selection) in states {
                    let frame = Frame(theme: theme, width: width, state: state, focus: focus, selection: selection)
                    frames.append(try frame.metadata(scale: scale, retained: retained))
                }
            }
        }
        try record(["platform": "macos", "frames": frames], to: url)
    }

    static func capture(
        _ root: NSView, panel: CGRect, window: NSWindow, state: String, dest: URL,
        trigger: ContinuousClock.Instant, retained: Bool
    ) throws -> [String: Any] {
        guard let appearance = root.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]),
            root.window === window, window.isVisible, window.isKeyWindow,
            root.visibleRect.contains(panel), panel.height == 40,
            let bitmap = root.bitmapImageRepForCachingDisplay(in: panel)
        else { throw Issue.environment }
        let focus: String
        let selection: String
        if let editor = window.firstResponder as? NSTextView {
            let range = editor.selectedRange()
            focus = "field"
            selection = range.length == 0 ? "caret-\(range.location)" : "range-\(range.location)-\(range.length)"
        } else {
            guard window.firstResponder === window else { throw Issue.focus }
            focus = "window"
            selection = "none"
        }
        let frame = Frame(
            theme: appearance == .darkAqua ? "dark" : "light", width: Int(panel.width),
            state: state, focus: focus, selection: selection)
        let scale = window.backingScaleFactor
        guard CGFloat(bitmap.pixelsWide) == panel.width * scale,
            CGFloat(bitmap.pixelsHigh) == panel.height * scale
        else { throw Issue.image }
        var row = try frame.metadata(scale: scale, retained: retained)
        let elapsed = trigger.duration(to: .now)
        root.cacheDisplay(in: panel, to: bitmap)
        log("\(frame.id) actual elapsed \(elapsed)")
        var bytes = Data(capacity: bitmap.pixelsWide * bitmap.pixelsHigh * 4)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { throw Issue.image }
                for channel in [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent] {
                    bytes.append(UInt8((min(1, max(0, channel)) * 255).rounded()))
                }
            }
        }
        try bytes.write(to: dest.appendingPathComponent(frame.id + ".raw"), options: .withoutOverwriting)
        row["sha256"] = sha256(bytes)
        return row
    }
}
