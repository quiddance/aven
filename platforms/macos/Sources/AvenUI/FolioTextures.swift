#if AVEN_FOLIO
    import AppKit
    import AVFoundation
    import CAvenFolio
    import SwiftUI

    struct FolioPixels: Sendable {
        let width: Int
        let height: Int
        let bytes: Data

        init?(_ image: CGImage) {
            let w = image.width, h = image.height
            guard w > 0, h > 0, w <= 4096, h <= 4096, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
                return nil
            }
            var data = Data(count: w * h * 4)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            width = w
            height = h
            bytes = data
        }

        static func decode(_ item: FolioMedia, file: URL?) async -> FolioPixels? {
            guard let file else { return nil }
            if item.kind == .image { return FolioMedia.readImage(file).flatMap(FolioPixels.init) }
            if item.kind == .page, let link = FolioLinkCache.read(file) { return await link.poster(item) }
            if item.kind == .video {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 960, height: 720)
                if let frame = try? await generator.image(at: .zero).image {
                    return await poster(item, frame: frame, missing: false)
                }
            }
            return nil
        }

        @MainActor static func poster(_ item: FolioMedia, frame: CGImage? = nil, missing: Bool) -> FolioPixels? {
            let card = FolioMediaCard(item: item, frame: frame, missing: missing)
            let renderer = ImageRenderer(content: card)
            renderer.scale = min(2, 1440 / CGFloat(item.width), 960 / CGFloat(item.height))
            return renderer.cgImage.flatMap(FolioPixels.init)
        }
    }

    @MainActor final class FolioTextures {
        // Page crops and playback controls depend on the saved card size.
        // Original image textures scale directly on the GPU.
        private struct Key: Equatable {
            let source: String
            let size: CGSize?

            init(_ item: FolioMedia) {
                source = item.source
                size = item.kind == .image ? nil : CGSize(width: item.width, height: item.height)
            }
        }

        private var loaded: [UInt32: Key] = [:]
        private var jobs: [UInt32: Task<Void, Never>] = [:]

        func clear() {
            for task in jobs.values { task.cancel() }
            jobs.removeAll()
            loaded.removeAll()
        }

        func sync(_ session: FolioSession, surface: OpaquePointer, view: FolioMetalView) {
            let media = session.status.media
            for (id, key) in loaded where media[String(id)].map(Key.init) != key {
                jobs.removeValue(forKey: id)?.cancel()
                loaded[id] = nil
                // Keep the last preview visible until its new crop is ready.
                if media[String(id)]?.source != key.source {
                    _ = aven_folio_image(surface, id, 0, 0, nil, 0)
                }
            }
            for (key, item) in media {
                guard let id = UInt32(key), loaded[id] == nil else { continue }
                let texture = Key(item)
                loaded[id] = texture
                let file = item.file(in: session.mediaDirectory)
                jobs[id] = Task { [weak self, weak view] in
                    let decoded = await FolioPixels.decode(item, file: file)
                    guard !Task.isCancelled, let self, let view, self.loaded[id] == texture else { return }
                    self.jobs[id] = nil
                    let missing = (item.kind.local && file == nil) || item.kind == .image || item.kind == .page
                    guard let raster = decoded ?? FolioPixels.poster(item, missing: missing) else { return }
                    let ok = raster.bytes.withUnsafeBytes { data in
                        aven_folio_image(
                            surface, id, UInt32(raster.width), UInt32(raster.height),
                            data.bindMemory(to: UInt8.self).baseAddress, data.count)
                    }
                    if !ok { view.session.mediaError = "Unable to display this media." }
                    view.needsDisplay = true
                }
            }
        }
    }
#endif
