#if AVEN_DESKTOP_FOLIO
    import AvenCore
    import CAvenFolio
    import Foundation

    public typealias DesktopFolioImageSink =
        @convention(c) (
            UnsafeMutableRawPointer, UInt32, UInt32, UnsafePointer<UInt8>?, Int
        ) -> Bool
    public typealias DesktopFolioImageDecoder =
        @convention(c) (
            UnsafePointer<UInt8>, Int, UInt32, UnsafeMutableRawPointer, DesktopFolioImageSink
        ) -> Bool

    // Canvas copies the preview while the native decoder still owns its storage.
    // The context is borrowed for one synchronous call and never stored in Canvas.
    private struct ImageUpload {
        let surface: OpaquePointer
        let id: UInt32
        let limit: UInt32
        var uploaded = false

        static func sink(
            _ context: UnsafeMutableRawPointer, _ width: UInt32, _ height: UInt32, _ pixels: UnsafePointer<UInt8>?,
            _ count: Int
        ) -> Bool {
            let upload = context.assumingMemoryBound(to: ImageUpload.self)
            let limit = upload.pointee.limit
            guard !upload.pointee.uploaded, let pixels, (1...limit).contains(width), (1...limit).contains(height),
                Int(width) * Int(height) * 4 == count
            else { return false }
            let ok = aven_folio_image(upload.pointee.surface, upload.pointee.id, width, height, pixels, count)
            upload.pointee.uploaded = ok
            return ok
        }
    }

    /// Surface-local cache. Document edits invalidate references, camera and drag
    /// events only affect visibility. Each paint drains at most one queued image.
    @MainActor
    final class DesktopFolioImages {
        static let byteLimit = 32 * 1024 * 1024

        private struct Status: Decodable {
            let media: [String: FolioMediaItem]
        }

        var decoder: DesktopFolioImageDecoder? {
            didSet {
                if oldValue == nil {
                    failures.removeAll()
                    changed = true
                }
            }
        }
        private var items = [UInt32: FolioMediaItem]()
        private var loaded = [UInt32: String]()
        private var failures = Set<UInt32>()
        private var queue = [UInt32]()
        private var dirty = true
        private var changed = true
        private var viewport = (0.0, 0.0)
        private var limit: UInt32 = 2048
        var pending: Bool { decoder != nil && loaded.count < 1024 && !queue.isEmpty }

        func reset() {
            loaded.removeAll()
            failures.removeAll()
            queue.removeAll()
            changed = true
            limit = 2048
        }

        func edit(_ event: FolioEvent, result: UInt32) {
            switch event {
            case FolioMediaChange, FolioDropMedia, FolioUndo, FolioRedo, FolioDelete, FolioBeginCopy,
                FolioCancel, FolioCommit:
                dirty = true
            case FolioPan, FolioZoom, FolioFit, FolioRecenter, FolioSetZoom, FolioMove, FolioMoveTransform:
                changed = true
            default:
                if result == 2 { changed = true }
            }
        }

        private func visible(_ id: UInt32, on canvas: OpaquePointer) -> Bool {
            var frame = [Double](repeating: 0, count: 5)
            // An overlap can hide the player frame while leaving the image partly visible.
            guard aven_folio_media_frame(canvas, id, &frame) else { return true }
            let radius = hypot(frame[2], frame[3]) / 2
            let x = frame[0] + frame[2] / 2
            let y = frame[1] + frame[3] / 2
            return x + radius > 0 && y + radius > 0 && x - radius < viewport.0 && y - radius < viewport.1
        }

        private func refresh(_ canvas: OpaquePointer) {
            guard dirty else { return }
            dirty = false
            let data = DesktopFolios.bytes(canvas, status: true)
            let status = data.flatMap { try? JSONDecoder().decode(Status.self, from: $0) }
            var next = [UInt32: FolioMediaItem]()
            for (key, item) in status?.media ?? [:] where item.kind == .image {
                if let id = UInt32(key) { next[id] = item }
            }
            failures = failures.filter { next[$0]?.source == items[$0]?.source }
            items = next
        }

        private func schedule(canvas: OpaquePointer, surface: OpaquePointer) {
            queue.removeAll()
            guard dirty || loaded.count < items.count else { return }
            refresh(canvas)
            let wanted = items.filter { visible($0.key, on: canvas) }
            // Only lower the resolution during the lifetime of a nonempty surface.
            // Panning across a bucket boundary must not reload every texture twice.
            var target: UInt32 = items.isEmpty ? 2048 : limit
            while target > 128 && Int(target * target) * wanted.count > 32 * 1024 * 1024 { target /= 2 }
            // Keep offscreen textures while they fit within the raster budget.
            let capacity = min(1024, 32 * 1024 * 1024 / Int(target * target))
            let evict = loaded.count + wanted.keys.filter { loaded[$0] == nil }.count > capacity
            let stale = loaded.filter {
                target != limit || items[$0.key]?.source != $0.value || (evict && wanted[$0.key] == nil)
            }
            for key in stale.keys {
                _ = aven_folio_image(surface, key, 0, 0, nil, 0)
                loaded[key] = nil
            }
            if !stale.isEmpty { failures.removeAll() }
            limit = target
            queue = wanted.keys.filter { loaded[$0] == nil && !failures.contains($0) }.sorted(by: >)
        }

        func prepare(
            canvas: OpaquePointer, surface: OpaquePointer, library: LocalFolioLibrary, id: UUID,
            width: Double, height: Double
        ) {
            guard let decoder else { return }
            if dirty || changed || viewport != (width, height) {
                viewport = (width, height)
                changed = false
                schedule(canvas: canvas, surface: surface)
            }
            guard pending, let key = queue.popLast(), let item = items[key] else { return }
            guard let entry = library.entry(id), (try? library.needsSharingClient(entry)) == false else {
                queue.removeAll()
                return
            }
            guard let data = item.imageData(in: library.mediaDirectory(id), limit: Self.byteLimit),
                upload(data, key, surface, decoder)
            else {
                failures.insert(key)
                return
            }
            loaded[key] = item.source
        }

        private func upload(
            _ data: Data, _ id: UInt32, _ surface: OpaquePointer, _ decoder: DesktopFolioImageDecoder
        ) -> Bool {
            var upload = ImageUpload(surface: surface, id: id, limit: limit)
            let accepted = data.withUnsafeBytes { bytes -> Bool in
                guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return false }
                return decoder(base, bytes.count, limit, &upload) { context, width, height, pixels, count in
                    ImageUpload.sink(context, width, height, pixels, count)
                }
            }
            if !accepted && upload.uploaded { _ = aven_folio_image(surface, id, 0, 0, nil, 0) }
            return accepted && upload.uploaded
        }
    }
#endif
