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
    public typealias DesktopFolioLinkPoster =
        @convention(c) (
            UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<UInt8>?,
            Int, UInt32, UInt32, UInt32, UnsafeMutableRawPointer, DesktopFolioImageSink
        ) -> Bool
    public typealias DesktopFolioOriginal =
        @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>, Int) -> Bool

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
            let selection: UInt32?
            let multiple: Int
            let connecting: Bool
            let movingObjects: Bool

            @MainActor init?(_ canvas: OpaquePointer) {
                guard let data = DesktopFolios.bytes(canvas, status: true),
                    let status = try? JSONDecoder().decode(Self.self, from: data)
                else { return nil }
                self = status
            }
        }

        static func imageExtension(_ data: Data) -> String? {
            if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }
            if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
            return nil
        }

        // Canvas may reuse object IDs after undo. Keep the original metadata,
        // never a path, caller-supplied replacement record or retained buffer.
        private var draft: (id: UInt32, original: FolioMediaItem)?
        private var interacting = false

        func invalidateDraft() {
            draft = nil
        }

        private func selected(_ id: UInt32, on canvas: OpaquePointer) -> FolioMediaItem? {
            guard id != 0, !interacting, let status = Status(canvas), status.selection == id,
                status.multiple == 0, !status.connecting, !status.movingObjects
            else { return nil }
            return status.media[String(id)]
        }

        func selectedLink(_ id: UInt32, on canvas: OpaquePointer, directory: URL) -> FolioLinkCache? {
            guard draft == nil else { return nil }
            return selected(id, on: canvas)?.linkCard(in: directory, using: aven_folio_provider)
        }

        func begin(
            _ id: UInt32, on canvas: OpaquePointer, directory: URL, context: UnsafeMutableRawPointer?,
            receive: DesktopFolioOriginal
        ) -> AvenFolioImage? {
            guard draft == nil, let item = selected(id, on: canvas), item.kind == .image, item.crop.count == 4,
                let bytes = item.imageData(in: directory, limit: Self.byteLimit), Self.imageExtension(bytes) != nil
            else { return nil }
            draft = (id, item)
            let accepted = bytes.withUnsafeBytes { buffer -> Bool in
                guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return false }
                return receive(context, base, buffer.count)
            }
            guard accepted, draft?.id == id else {
                invalidateDraft()
                return nil
            }
            return AvenFolioImage(
                crop: AvenFolioCrop(x: item.crop[0], y: item.crop[1], width: item.crop[2], height: item.crop[3]),
                width: UInt32(item.width), height: UInt32(item.height), turns: UInt8(item.turns), flipped: item.flipped)
        }

        func finish(
            _ id: UInt32, on canvas: OpaquePointer, directory: URL, frame: AvenFolioImage?
        ) -> UInt32 {
            guard let draft, draft.id == id else { return 0 }
            invalidateDraft()
            guard let frame else { return 1 }
            guard var item = selected(id, on: canvas), item == draft.original, item.file(in: directory) != nil
            else { return 0 }
            item.crop = [frame.crop.x, frame.crop.y, frame.crop.width, frame.crop.height]
            item.width = Int(frame.width)
            item.height = Int(frame.height)
            item.turns = Int(frame.turns)
            item.flipped = frame.flipped
            guard item != draft.original else { return 1 }
            // Canvas validates the full crop, size and orientation, then records
            // the single media command against the still-selected original.
            guard let record = try? JSONEncoder().encode(item) else { return 0 }
            let result = record.withUnsafeBytes {
                aven_folio_event(
                    canvas, FolioMediaChange, 0, Double(id), 1, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
            guard result == 2 else { return 0 }
            edit(FolioMediaChange, result: result)
            return result
        }

        var decoder: DesktopFolioImageDecoder? {
            didSet {
                if (oldValue == nil) != (decoder == nil) {
                    failures.removeAll()
                    dirty = true
                }
            }
        }
        var poster: DesktopFolioLinkPoster? {
            didSet {
                if (oldValue == nil) != (poster == nil) {
                    failures.removeAll()
                    dirty = true
                }
            }
        }
        private var items = [UInt32: FolioMediaItem]()
        private var loaded = [UInt32: FolioMediaItem]()
        private var failures = Set<UInt32>()
        private var queue = [UInt32]()
        private var dirty = true
        private var changed = true
        private var viewport = (0.0, 0.0)
        private var limit: UInt32 = 2048
        var pending: Bool { (decoder != nil || poster != nil) && !queue.isEmpty }

        func reset() {
            invalidateDraft()
            loaded.removeAll()
            failures.removeAll()
            queue.removeAll()
            changed = true
            limit = 2048
        }

        func edit(_ event: FolioEvent, result: UInt32) {
            if result != 0 { invalidateDraft() }
            // An in-progress shape or transform can leave the previous image
            // selected even when Canvas reports no object drag.
            if result == 3 {
                interacting = true
            } else if result == 2 || event == FolioCommit || event == FolioCancel || event == FolioClearSelection {
                interacting = false
            }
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
            let status = Status(canvas)
            var next = [UInt32: FolioMediaItem]()
            for (key, item) in status?.media ?? [:] {
                let card = item.kind == .page || !item.kind.local
                guard (item.kind == .image && decoder != nil) || (card && poster != nil) else { continue }
                if let id = UInt32(key) { next[id] = item }
            }
            failures = failures.filter { next[$0] == items[$0] }
            items = next
        }

        private func schedule(canvas: OpaquePointer, surface: OpaquePointer) {
            guard dirty || !queue.isEmpty || loaded.count < items.count else { return }
            queue.removeAll()
            refresh(canvas)
            let wanted = items.filter { visible($0.key, on: canvas) }
            // Only lower the resolution during the lifetime of a nonempty surface.
            // Panning across a bucket boundary must not reload every texture twice.
            var target: UInt32 = items.isEmpty ? 2048 : limit
            while target > 128 && Int(target * target) * wanted.count > 32 * 1024 * 1024 { target /= 2 }
            // Keep offscreen textures while they fit within the raster budget.
            let capacity = min(1024, 32 * 1024 * 1024 / Int(target * target))
            let evict = loaded.count + wanted.keys.filter { loaded[$0] == nil }.count > capacity
            let stale = loaded.filter { key, item in
                guard target == limit, let current = items[key],
                    current.source == item.source, current.kind == item.kind
                else { return true }
                // An offscreen card can change size through undo or a group transform.
                // Drop that stale texture so it gets scheduled when it returns to view.
                return wanted[key] == nil && (evict || (item.kind != .image && item != current))
            }
            for key in stale.keys {
                _ = aven_folio_image(surface, key, 0, 0, nil, 0)
                loaded[key] = nil
            }
            if !stale.isEmpty { failures.removeAll() }
            limit = target
            // Keep a card's old texture visible until its new proportions are rendered.
            queue = wanted.keys.filter {
                guard !failures.contains($0) else { return false }
                return loaded[$0] == nil || (wanted[$0]?.kind != .image && loaded[$0] != wanted[$0])
            }.sorted(by: >)
        }

        func prepare(
            canvas: OpaquePointer, surface: OpaquePointer, library: LocalFolioLibrary, id: UUID,
            width: Double, height: Double
        ) {
            guard decoder != nil || poster != nil else { return }
            if dirty || changed || viewport != (width, height) {
                viewport = (width, height)
                changed = false
                schedule(canvas: canvas, surface: surface)
            }
            guard pending, let key = queue.popLast(), let item = items[key] else { return }
            guard loaded[key] != nil || loaded.count < 1024 else {
                queue.removeAll()
                return
            }
            guard let entry = library.entry(id), (try? library.needsSharingClient(entry)) == false else {
                queue.removeAll()
                return
            }
            guard upload(item, key, surface, library.mediaDirectory(id)) else {
                failures.insert(key)
                return
            }
            loaded[key] = item
        }

        private func upload(
            _ item: FolioMediaItem, _ id: UInt32, _ surface: OpaquePointer, _ directory: URL
        ) -> Bool {
            var upload = ImageUpload(surface: surface, id: id, limit: limit)
            let sink: DesktopFolioImageSink = { context, width, height, pixels, count in
                ImageUpload.sink(context, width, height, pixels, count)
            }
            let accepted: Bool
            if let poster, let page = item.linkCard(in: directory, using: aven_folio_provider),
                let width = UInt32(exactly: item.width), let height = UInt32(exactly: item.height)
            {
                accepted = (page.preview ?? Data()).withUnsafeBytes { bytes in
                    poster(
                        page.url.absoluteString, item.name, page.summary ?? "",
                        bytes.isEmpty ? nil : bytes.bindMemory(to: UInt8.self).baseAddress,
                        bytes.count, width, height, limit, &upload, sink)
                }
            } else if let decoder, let data = item.imageData(in: directory, limit: Self.byteLimit) {
                accepted = data.withUnsafeBytes { bytes in
                    guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return false }
                    return decoder(base, bytes.count, limit, &upload, sink)
                }
            } else {
                return false
            }
            if !accepted && upload.uploaded { _ = aven_folio_image(surface, id, 0, 0, nil, 0) }
            return accepted && upload.uploaded
        }
    }
#endif
