import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum ScreenshotWallpaper {
    @MainActor
    static func load(for screen: NSScreen?) async -> NSImage? {
        guard let screen = screen ?? NSScreen.main,
            let source = NSWorkspace.shared.desktopImageURL(for: screen), source.isFileURL
        else { return nil }
        let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let mode = display.flatMap(CGDisplayCopyDisplayMode)
        let width = mode?.pixelWidth ?? Int(screen.frame.width * screen.backingScaleFactor)
        let height = mode?.pixelHeight ?? Int(screen.frame.height * screen.backingScaleFactor)
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches/"
                + "extension-com.apple.wallpaper.extension.image", isDirectory: true)
        guard let image = await load(source: source, cache: directory, width: width, height: height) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    static func load(source: URL, cache: URL, width: Int, height: Int) async -> CGImage? {
        guard source.isFileURL else { return nil }
        if let image = still(at: source) { return image }
        let type = UTType(filenameExtension: source.pathExtension)
        if type?.conforms(to: .movie) == true {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 3072, height: 3072)
            return (try? await generator.image(at: .zero))?.image
        }
        guard type?.conforms(to: .image) == true, !Task.isCancelled else { return nil }
        // shortcut: macOS does not expose the original URL for a cached render, so only use an unambiguous display match.
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: cache, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let size = "-\(width)-\(height)-"
        let matches = files.filter { $0.pathExtension == "bmp" && $0.lastPathComponent.contains(size) }
        guard matches.count == 1, let cached = matches.first else { return nil }
        return still(at: cached)
    }

    private static func still(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3072,
            ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options)
    }
}
