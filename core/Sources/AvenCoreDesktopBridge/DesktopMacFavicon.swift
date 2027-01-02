#if os(macOS)
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Only immutable, already admitted saved bytes cross to the worker. No
    /// workspace handles, URLs or decoded images survive a conversion.
    enum DesktopMacFavicon {
        static func prepare(_ bytes: Data) async -> Data? {
            guard !Task.isCancelled, !bytes.isEmpty, bytes.count <= desktopFaviconByteLimit else { return nil }
            let worker = Task.detached(priority: .utility) {
                autoreleasepool { convert(bytes) }
            }
            return await withTaskCancellationHandler(
                operation: {
                    await worker.value
                },
                onCancel: {
                    worker.cancel()
                })
        }

        private static func convert(_ bytes: Data) -> Data? {
            guard !Thread.isMainThread, !Task.isCancelled else { return nil }
            let tiff = bytes.starts(with: [0x49, 0x49, 42, 0]) || bytes.starts(with: [0x4d, 0x4d, 0, 42])
            guard
                tiff || bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
                    || bytes.starts(with: [0xff, 0xd8, 0xff]),
                let source = CGImageSourceCreateWithData(
                    bytes as CFData,
                    [kCGImageSourceShouldCache: false] as CFDictionary),
                CGImageSourceGetStatus(source) == .statusComplete,
                let type = CGImageSourceGetType(source) as String?,
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int,
                (1...4096).contains(width), (1...4096).contains(height), width * height <= 16_000_000
            else { return nil }
            if type == UTType.png.identifier || type == UTType.jpeg.identifier { return bytes }
            guard tiff, type == UTType.tiff.identifier, !Task.isCancelled,
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: min(256, max(width, height)),
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                    ] as CFDictionary),
                CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                image.width <= 256, image.height <= 256, !Task.isCancelled
            else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), output.length <= desktopFaviconByteLimit else { return nil }
            return output as Data
        }
    }
#endif
