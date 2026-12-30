#if AVEN_FOLIO_SHARING
    import AvenCore
    import CryptoKit
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// A sharing adapter owns its cache. Originals never leave the local media directory.
    @MainActor
    final class FolioSharedImage {
        private let previews = NSCache<NSData, NSData>()

        init() {
            previews.totalCostLimit = FolioMediaManifest.maxBytes
            previews.countLimit = FolioMediaManifest.maxChunks
        }

        func png(_ data: Data) throws -> Data {
            let key = Data(SHA256.hash(data: data)) as NSData
            if let cached = previews.object(forKey: key) { return cached as Data }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2048,
                    ] as CFDictionary)
            else { throw ShareFailure.invalid }
            let bytes = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    bytes, UTType.png.identifier as CFString, 1, nil)
            else { throw ShareFailure.invalid }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw ShareFailure.invalid }
            guard bytes.length <= FolioMediaManifest.maxBytes else { throw ShareFailure.tooLarge }
            previews.setObject(bytes, forKey: key, cost: bytes.length)
            return bytes as Data
        }
    }
#endif
