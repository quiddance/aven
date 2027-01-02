import AppKit
import CryptoKit
#if PRESETS
    import AvenCore
#endif

enum Issue: Error {
    case resources, environment, activation, state, image
    case row(String)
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

    #if FOOTER
        static let widths = [320]
        static let journey = "sidebar-footer"
        var size: CGSize { CGSize(width: CGFloat(width), height: 44) }
        var right: Bool { index & 2 != 0 }
        var selection: String { index & 1 == 0 ? "work" : "home" }
        var state: String { (right ? "right-" : "left-") + selection }
    #elseif EMPTY_DOWNLOADS
        static let widths = [420]
        static let journey = "library-downloads"
        var size: CGSize { CGSize(width: CGFloat(width), height: 400) }
        var state: String { "empty" }
        var selection: String { "none" }
    #elseif LOADING
        static let widths = [320]
        static let journey = "page-loading"
        var size: CGSize { CGSize(width: CGFloat(width), height: 180) }
        var progress: Double { index == 0 ? 0.20 : 0.85 }
        var state: String { index == 0 ? "progress-20" : "progress-85" }
        var selection: String { "none" }
        // Opposite endpoints keep the flat pane stable across display color profiles.
        var paneGray: Int { dark ? 255 : 0 }
    #elseif REGULAR_TAB
        static let widths = [300, 244]
        static let journey = "sidebar-regular-tab"
        var size: CGSize { CGSize(width: CGFloat(width), height: 37) }
        var state: String { ["inactive", "active", "selected"][index] }
        var selection: String { index == 2 ? "selected" : "none" }
    #elseif NEW_TAB
        static let widths = [300, 244]
        static let journey = "sidebar-new-tab"
        var size: CGSize { CGSize(width: CGFloat(width), height: 36) }
        var state: String { "resting" }
        var selection: String { "none" }
    #elseif PRESETS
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
                #if FOOTER
                    for index in 0...3 {
                        frames.append(Frame(dark: dark, width: width, index: index))
                    }
                #elseif REGULAR_TAB
                    for index in 0...2 {
                        frames.append(Frame(dark: dark, width: width, index: index))
                    }
                #elseif NEW_TAB || EMPTY_DOWNLOADS
                    frames.append(Frame(dark: dark, width: width, index: 0))
                #else
                    for index in 0...1 {
                        frames.append(Frame(dark: dark, width: width, index: index))
                    }
                #endif
            }
        }
        return frames
    }

    func metadata(scale: CGFloat) throws -> [String: Any] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let workspace = NSWorkspace.shared
        #if FOOTER
            guard scale == 1 else { throw Issue.environment }
        #endif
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
        private func verifyPreset(_ root: NSView, window: NSWindow, bitmap: NSBitmapImageRep?) throws {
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
                // SwiftUI can omit its buttons from the in-process accessibility tree.
                // Convert from the real scrolled document, never an assumed initial offset.
                let scrolls = descendants(root, NSScrollView.self)
                guard scrolls.count == 1, let scroll = scrolls.first, let document = scroll.documentView,
                    scroll.window === window, !scroll.isHiddenOrHasHiddenAncestor
                else { try reject("reference scroll views \(scrolls.count), expected one visible document") }
                let viewport = scroll.contentView
                clip = viewport.convert(viewport.visibleRect, to: nil)
                let bounds = document.bounds
                let offset = scroll.documentVisibleRect
                // Pinned SpaceIconPicker uses six flexible columns, 6pt gaps and 34pt rows.
                guard bounds.width > 30, abs(bounds.height - 554) <= 1, abs(clip.height - 194) <= 1 else {
                    try reject("grid document \(bounds), visible \(offset), clip \(clip)")
                }
                let width = (bounds.width - 30) / 6
                func rect(_ index: Int) -> CGRect {
                    let top = CGFloat(index / 6) * 40
                    let y = document.isFlipped ? bounds.minY + top : bounds.maxY - top - 34
                    let x = bounds.minX + CGFloat(index % 6) * (width + 6)
                    return document.convert(CGRect(x: x, y: y, width: width, height: 34), to: nil)
                }
                tile = rect(preset)
                if let bitmap {
                    let capture = root.convert(root.bounds, to: nil)
                    let visible = clip.intersection(capture)
                    let scale = window.backingScaleFactor
                    // The selection stroke uses 70% accent tint. Sample the two straight
                    // horizontal edges, away from glyphs and rounded corners. Allow a point
                    // of raster rounding, but require color across both edges of one tile.
                    func tinted(_ frame: CGRect) throws -> Bool {
                        let center = frame.midX - capture.minX
                        for edge in [capture.maxY - frame.maxY + 0.5, capture.maxY - frame.minY - 0.5] {
                            var hits = 0
                            for dx in stride(from: -12, through: 12, by: 3) {
                                let x = Int((center + CGFloat(dx)) * scale)
                                for y in Int((edge - 1) * scale)...Int((edge + 1) * scale) {
                                    guard (0..<bitmap.pixelsWide).contains(x), (0..<bitmap.pixelsHigh).contains(y),
                                        let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                                    else { throw Issue.image }
                                    let r = color.redComponent, g = color.greenComponent, b = color.blueComponent
                                    if max(r, g, b) - min(r, g, b) > 0.22 {
                                        hits += 1
                                        break
                                    }
                                }
                            }
                            if hits < 7 { return false }
                        }
                        return true
                    }
                    var marked = [Int]()
                    for index in SpaceSymbols.presets.indices {
                        let candidate = rect(index)
                        if visible.contains(candidate), try tinted(candidate) { marked.append(index) }
                    }
                    guard marked == [preset] else {
                        try reject("reference tinted indices \(marked), tile \(tile), offset \(offset), clip \(clip)")
                    }
                }
            #else
                let buttons = descendants(root, NSButton.self)
                let selected = buttons.filter { $0.isAccessibilitySelected() }
                let matches = buttons.filter { $0.accessibilityLabel() == expected }
                guard selected.count == 1, let button = selected.first, matches.count == 1, matches.first === button,
                    button.window === window, !button.isHiddenOrHasHiddenAncestor, button.isEnabled,
                    let scroll = button.enclosingScrollView, scroll.accessibilityLabel() == "Icons"
                else {
                    try reject("Eidos buttons \(buttons.count), matching \(matches.count), selected \(selected.count)")
                }
                let viewport = scroll.contentView
                tile = button.convert(button.bounds, to: nil)
                clip = viewport.convert(viewport.visibleRect, to: nil)
                if preset == 32 && abs(tile.midY - clip.midY) > 1 {
                    try reject("Eidos Person tile \(tile) not centered in \(clip)")
                }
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

    #if EMPTY_DOWNLOADS
        private func verifyDownloads(_ root: NSView) throws {
            func descendants<T: NSView>(_ parent: NSView, _ type: T.Type) -> [T] {
                parent.subviews.flatMap { child -> [T] in
                    if let match = child as? T { return [match] }
                    return descendants(child, type)
                }
            }
            #if REFERENCE
                let lists = descendants(root, NSScrollView.self)
                guard lists.count == 1, let list = lists.first, list.documentView != nil,
                    !list.isHiddenOrHasHiddenAncestor, list.bounds.width > 0, list.bounds.height > 0
                else { throw Issue.row("\(id) expected one visible DownloadList, scroll views=\(lists.count)") }
            #else
                let fields = descendants(root, NSTextField.self)
                let editors = fields.filter(\.isEditable)
                let buttons = descendants(root, NSButton.self)
                let prompt = "Search Downloads…"
                guard editors.count == 1, let editor = editors.first, editor.isEnabled,
                    editor.stringValue.isEmpty, editor.accessibilityLabel() == prompt,
                    (editor.placeholderAttributedString?.string ?? editor.placeholderString) == prompt,
                    buttons.count == 1, let button = buttons.first, button.isEnabled,
                    button.accessibilityLabel() == "Filter Downloads", button.toolTip == "Filter Downloads",
                    !button.isHiddenOrHasHiddenAncestor, !button.bounds.isEmpty,
                    button.bounds.width == 36, descendants(button, NSTextField.self).isEmpty,
                    descendants(button, NSImageView.self).count == 1,
                    let glyph = descendants(button, NSImageView.self).first,
                    !glyph.isHiddenOrHasHiddenAncestor, !glyph.bounds.isEmpty, glyph.image?.isTemplate == true,
                    fields.allSatisfy({ !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty }),
                    fields.filter({ !$0.isEditable && !$0.isDescendant(of: button) }).map(\.stringValue)
                        == ["\u{F132}", "No Downloads Yet", "Your downloaded files will appear here."]
                else { throw Issue.row("\(id) unexpected empty Downloads controls or result") }
            #endif
        }

        /// Presence checks only. Retain every pixel in the paired comparison.
        private func verifyDownloadsInk(_ bytes: Data, scale: CGFloat) throws {
            let strideWidth = Int(size.width * scale) * 4
            guard stride(from: 3, to: bytes.count, by: 4).allSatisfy({ bytes[$0] == 255 }) else { throw Issue.image }
            func ink(_ x: Int, _ y: Int) -> Bool {
                let offset = y * strideWidth + x * 4
                return (0..<3).allSatisfy { abs(Int(bytes[offset + $0]) - Int(bytes[$0])) > 32 }
            }
            // The two renderers may place the header and results at different heights.
            for range in [18..<46, 52..<200, 304..<409] {
                var count = 0
                for y in 0..<Int(64 * scale) {
                    for x in Int(CGFloat(range.lowerBound) * scale)..<Int(CGFloat(range.upperBound) * scale)
                    where ink(x, y) {
                        count += 1
                    }
                }
                guard CGFloat(count) >= 6 * scale * scale else {
                    throw Issue.row("\(id) missing header ink x=\(range), pixels=\(count)")
                }
            }
            // Find the arrow and two independent text bands below the header.
            var bands: [ClosedRange<Int>] = []
            for y in Int(80 * scale)..<Int(size.height * scale) {
                var count = 0
                for x in Int(40 * scale)..<Int(380 * scale) where ink(x, y) { count += 1 }
                if CGFloat(count) < 2 * scale { continue }
                if let last = bands.last, CGFloat(y - last.upperBound) <= 2 * scale {
                    bands[bands.count - 1] = last.lowerBound...y
                } else {
                    bands.append(y...y)
                }
            }
            let heights = bands.map { CGFloat($0.count) / scale }.filter { $0 >= 5 }
            guard heights.count >= 3, heights[0] >= 20 else {
                throw Issue.row("\(id) missing icon, title or description, ink bands=\(bands)")
            }
        }
    #endif

    #if LOADING
        /// Check the common leading arc and the extra lower arc at 85% in pane coordinates.
        /// Compare opaque pixels directly. Preserve the entire viewport, including shadows.
        private func verifyLoading(_ bytes: Data, scale: CGFloat, dest: URL) throws {
            let strideWidth = Int(size.width * scale) * 4
            func offset(_ x: CGFloat, _ y: CGFloat) -> Int {
                Int(y * scale) * strideWidth + Int(x * scale) * 4
            }
            let center = offset(286, 34)
            guard stride(from: 3, to: bytes.count, by: 4).allSatisfy({ bytes[$0] == 255 }),
                (0..<3).allSatisfy({ abs(Int(bytes[$0]) - paneGray) <= 3 }),
                (0..<3).allSatisfy({ abs(Int(bytes[center + $0]) - paneGray) >= 10 })
            else {
                let corner = Array(bytes.prefix(4))
                let badge = Array(bytes[center..<(center + 4)])
                throw Issue.row("\(id) expected pane \(paneGray), corner \(corner), badge \(badge), scale \(scale)")
            }

            var previous: Data?
            if index == 1 {
                let first = Frame(dark: dark, width: width, index: 0)
                let data = try Data(contentsOf: dest.appendingPathComponent(first.id + ".raw"))
                guard data.count == bytes.count else { throw Issue.image }
                previous = data
            }
            var leading = 0
            var lower = 0
            for y in Int(23 * scale)..<Int(45 * scale) {
                for x in Int(275 * scale)..<Int(297 * scale) {
                    let dx = (CGFloat(x) + 0.5) / scale - 286
                    let dy = (CGFloat(y) + 0.5) / scale - 34
                    guard (6...11).contains(hypot(dx, dy)) else { continue }
                    let pixel = y * strideWidth + x * 4
                    let ink = (0..<3).contains { abs(Int(bytes[pixel + $0]) - Int(bytes[center + $0])) > 64 }
                    if ink && dx > 0 && dy < -2 { leading += 1 }
                    if ink && dy > 2 {
                        if let previous {
                            guard
                                (0..<3).contains(where: {
                                    abs(Int(bytes[pixel + $0]) - Int(previous[pixel + $0])) > 48
                                })
                            else { continue }
                        }
                        lower += 1
                    }
                }
            }
            let area = scale * scale
            guard CGFloat(leading) >= 5 * area, index == 0 ? lower == 0 : CGFloat(lower) >= 14 * area
            else { throw Issue.row("\(id) unexpected progress arc leading=\(leading) lower=\(lower) scale=\(scale)") }
        }
    #endif

    #if FOOTER && !REFERENCE
        private func verifyFooter(_ root: NSView) throws {
            func buttons(_ parent: NSView) -> [NSButton] {
                parent.subviews.flatMap { child -> [NSButton] in
                    if let button = child as? NSButton { return [button] }
                    return buttons(child)
                }
            }
            let controls = buttons(root).sorted {
                $0.convert($0.bounds, to: root).minX < $1.convert($1.bounds, to: root).minX
            }
            let labels = controls.map { $0.accessibilityLabel() ?? "" }
            let ends = right ? ["Create New", "View Library"] : ["View Library", "Create New"]
            let frames = controls.map { $0.convert($0.bounds, to: root) }
            guard labels == [ends[0], "Space Work", "Space Home", ends[1]],
                controls[1].isAccessibilitySelected() == (index & 1 == 0),
                controls[2].isAccessibilitySelected() == (index & 1 == 1),
                controls.allSatisfy({
                    $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor && $0.visibleRect.contains($0.bounds)
                }),
                frames.map(\.minX) == [12, 126, 166, 280],
                frames.allSatisfy({ $0.width == 28 && $0.height == 28 && root.bounds.contains($0) })
            else { throw Issue.row("\(id) footer buttons=\(labels) frames=\(frames)") }
        }
    #endif

    func capture(_ root: NSView, window: NSWindow, dest: URL) throws -> [String: Any] {
        func verify(_ bitmap: NSBitmapImageRep? = nil) throws {
            guard NSApp.isActive, window.isKeyWindow, NSApp.keyWindow === window, window.isVisible,
                window.firstResponder === window, root.window === window, root.bounds.size == size,
                root.visibleRect.contains(root.bounds),
                root.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance
            else {
                throw Issue.row(
                    "\(id) active=\(NSApp.isActive) key=\(window.isKeyWindow && NSApp.keyWindow === window) "
                        + "visible=\(window.isVisible) responder=\(window.firstResponder === window) "
                        + "attached=\(root.window === window) bounds=\(root.bounds) expected=\(size) "
                        + "clip=\(root.visibleRect) appearance=\(root.effectiveAppearance.name.rawValue)")
            }
            #if NEW_TAB || REGULAR_TAB || LOADING || EMPTY_DOWNLOADS || FOOTER
                guard !window.frame.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0,
                    window.screen?.visibleFrame.contains(window.frame) == true
                else { throw Issue.row("\(id) pointer, pressed button or offscreen window") }
                #if FOOTER
                    #if !REFERENCE
                        try verifyFooter(root)
                    #endif
                #elseif EMPTY_DOWNLOADS
                    try verifyDownloads(root)
                #elseif !REFERENCE && !LOADING
                    func buttons(_ parent: NSView) -> [NSButton] {
                        parent.subviews.flatMap { child -> [NSButton] in
                            if let button = child as? NSButton { return [button] }
                            return buttons(child)
                        }
                    }
                    #if REGULAR_TAB
                        let expected = ["Example", "Example, Active", "Example, In tab selection"][index]
                    #else
                        let expected = "New Tab"
                    #endif
                    let matches = buttons(root)
                    guard matches.count == 1, let button = matches.first else {
                        throw Issue.row("\(id) button count=\(matches.count)")
                    }
                    guard button.isEnabled,
                        button.accessibilityLabel() == expected, !button.isHiddenOrHasHiddenAncestor,
                        button.convert(button.bounds, to: root) == root.bounds,
                        button.visibleRect.contains(button.bounds)
                    else {
                        throw Issue.row(
                            "\(id) enabled=\(button.isEnabled) labelMatches=\(button.accessibilityLabel() == expected) "
                                + "hidden=\(button.isHiddenOrHasHiddenAncestor) bounds=\(button.bounds) "
                                + "inRoot=\(button.convert(button.bounds, to: root)) expected=\(root.bounds) "
                                + "clip=\(button.visibleRect)")
                    }
                #endif
            #elseif PRESETS
                try verifyPreset(root, window: window, bitmap: bitmap)
            #endif
        }
        try verify()
        let scale = window.backingScaleFactor
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds),
            CGFloat(bitmap.pixelsWide) == size.width * scale, CGFloat(bitmap.pixelsHigh) == size.height * scale
        else { throw Issue.image }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try verify(bitmap)
        var bytes = Data(capacity: bitmap.pixelsWide * bitmap.pixelsHigh * 4)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { throw Issue.image }
                for channel in [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent] {
                    bytes.append(UInt8((min(1, max(0, channel)) * 255).rounded()))
                }
            }
        }
        #if FOOTER
            guard scale == 1, stride(from: 3, to: bytes.count, by: 4).allSatisfy({ bytes[$0] == 255 })
            else { throw Issue.image }
            // Count glyph contrast independently of the much lighter selection fill.
            for center in [26, 140, 180, 294] {
                var ink = 0
                for y in 4..<32 {
                    for x in (center - 14)..<(center + 14) {
                        let offset = (y * width + x) * 4
                        if (0..<3).contains(where: { abs(Int(bytes[offset + $0]) - Int(bytes[$0])) > 45 }) {
                            ink += 1
                        }
                    }
                }
                guard ink >= 6 else { throw Issue.row("\(id) missing footer ink near \(center)") }
            }
        #elseif EMPTY_DOWNLOADS
            try verifyDownloadsInk(bytes, scale: scale)
        #elseif LOADING
            try verifyLoading(bytes, scale: scale, dest: dest)
        #elseif NEW_TAB || REGULAR_TAB
            // Check the glyph and title independently in logical points.
            // These checks never alter the full viewport saved below.
            guard stride(from: 3, to: bytes.count, by: 4).allSatisfy({ bytes[$0] == 255 }) else { throw Issue.image }
            #if REGULAR_TAB
                // Sample inside the resting row, away from the title and rounded corners.
                let background = ((bitmap.pixelsHigh / 2) * bitmap.pixelsWide + bitmap.pixelsWide / 2) * 4
            #else
                let background = 0
            #endif
            func inkArea(_ xRange: Range<Int>) -> CGFloat {
                var pixels = 0
                for y in Int(8 * scale)..<Int(28 * scale) {
                    for x in Int(CGFloat(xRange.lowerBound) * scale)..<Int(CGFloat(xRange.upperBound) * scale) {
                        let offset = (y * bitmap.pixelsWide + x) * 4
                        if (0..<3).allSatisfy({ abs(Int(bytes[offset + $0]) - Int(bytes[background + $0])) > 16 }) {
                            pixels += 1
                        }
                    }
                }
                return CGFloat(pixels) / (scale * scale)
            }
            #if REGULAR_TAB
                guard inkArea(10..<27) >= 6, inkArea(37..<105) >= 32 else { throw Issue.image }
            #else
                guard inkArea(12..<26) >= 6, inkArea(34..<100) >= 32 else { throw Issue.image }
            #endif
        #endif
        try bytes.write(to: dest.appendingPathComponent(id + ".raw"), options: .withoutOverwriting)
        var row = try metadata(scale: scale)
        row["sha256"] = sha256(bytes)
        return row
    }
}
