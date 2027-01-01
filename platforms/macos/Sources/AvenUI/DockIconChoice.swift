import AppKit
import AvenCore
import AvenKit

enum DockIconChoice {
    static func image(_ preset: AppIconPreset) -> NSImage? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        return NSImage(contentsOf: resources.appendingPathComponent("AvenIcons/\(preset.rawValue).png"))
    }

    @MainActor static func restore(_ store: AvenStore) {
        let preferences = store.preferences
        if let design = preferences.customIcon {
            // Workspace restores can leave a missing or stale export. The validated
            // recipe is authoritative, even when another icon.png is present.
            if let custom = AppIconArtwork(design: design).render() {
                apply(nil, image: NSImage(cgImage: custom, size: .zero))
                return
            }
            store.error = "Aven couldn’t restore your custom icon."
        }
        if let preset = AppIconPreset(rawValue: preferences.icon), let image = image(preset) {
            apply(preset, image: image)
        }
    }

    @MainActor @discardableResult
    static func apply(_ preset: AppIconPreset?, image: NSImage) -> Bool {
        NSApp.applicationIconImage = image
        guard let identifier = Bundle.main.bundleIdentifier,
            identifier == "dev.aven.browser" || BrowserDistribution.isNightly(),
            !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--aven-smoke-") })
        else { return true }
        let domain = identifier + ".docktile"
        if let preset { return publish(preset.rawValue, domain: domain) }
        guard let data = tilePixels(image) else { return false }
        return publish(data, domain: domain)
    }

    // AvenDockTile.m accepts exactly 256 × 256 premultiplied sRGB pixels.
    static func tilePixels(_ image: NSImage) -> Data? {
        let side = 256
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let rgb = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let bytes = context.data
        else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        return withExtendedLifetime(context) { Data(bytes: bytes, count: side * side * 4) }
    }

    // Publishing one value also updates an already hosted tile after custom-to-custom edits.
    static func publish(_ choice: Any, domain: String) -> Bool {
        let key = "variant" as CFString
        let suite = domain as CFString
        let previous = CFPreferencesCopyAppValue(key, suite)
        guard !(previous as? NSObject ?? NSNull()).isEqual(choice) else { return true }
        CFPreferencesSetAppValue(key, choice as CFPropertyList, suite)
        guard CFPreferencesAppSynchronize(suite) else {
            CFPreferencesSetAppValue(key, previous, suite)
            return false
        }
        DistributedNotificationCenter.default().postNotificationName(
            .init(domain + ".changed"), object: nil, userInfo: nil, deliverImmediately: true)
        return true
    }
}
