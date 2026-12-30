import AvenKit
import SwiftUI

struct FolioAddressDrag: ViewModifier {
    @ObservedObject var store: AvenStore

    @ViewBuilder func body(content: Content) -> some View {
        #if AVEN_FOLIO
            if !store.isPrivate, store.visibleTabIDs.contains(where: { store.tab($0)?.folioID != nil }),
                let url = store.selectedPage?.url, FolioLinkCache.allowed(url)
            {
                content.onDrag { NSItemProvider(object: url as NSURL) }
                    .accessibilityHint("Drag to a Folio to save the link and visible page.")
            } else {
                content
            }
        #else
            content
        #endif
    }
}

#if AVEN_FOLIO
    import AvenBridge
    import CAvenFolio
    import ImageIO
    import UniformTypeIdentifiers

    extension FolioMetalView: NSMenuItemValidation {
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            guard item.action == #selector(pasteOnCanvas(_:)) else { return true }
            guard canPasteOnCanvas else { return false }
            let board = session.browser?.pasteboard ?? .general
            return board.availableType(from: FolioDrop.types) != nil || !FolioDrop.imageTypes(board).isEmpty
        }

        @discardableResult
        func pasteContent(from board: NSPasteboard) -> Bool {
            guard canPasteOnCanvas else { return false }
            if let store = session.browser, store.isPrivate || store.isSpaceLocked(store.space.id) { return false }
            guard let payload = FolioDrop.payload(board) else {
                guard let text = board.string(forType: .string),
                    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return false }
                session.tool = .select
                session.send(
                    FolioPasteText,
                    text: text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
                needsDisplay = true
                return session.status.selection != nil
            }
            var source: FolioDrop.Source?
            if case .web(let url, _) = payload {
                // Only capture a visible page matching the pasted address, never an unrelated pane.
                if let store = session.browser, let tab = session.folioTabID, store.visibleTabIDs.contains(tab) {
                    source = store.visibleTabIDs.first { store.pages[$0]?.url == url }
                        .map { FolioDrop.Source(id: $0, page: store.pages[$0]) }
                }
            }
            return drop.insert(payload, from: source, at: CGPoint(x: bounds.midX, y: bounds.midY), in: self)
        }
    }

    @MainActor final class FolioDrop {
        private static let images: [NSPasteboard.PasteboardType] =
            [.png, .tiff]
            + [UTType.jpeg, .gif, .webP, .heic, .heif, .bmp, .image].map { NSPasteboard.PasteboardType($0.identifier) }
        static let types: [NSPasteboard.PasteboardType] = images + [.fileURL, .URL, .string]
        // A tab can navigate or replace its AVPage while a drag is in progress.
        @MainActor struct Source {
            let id: UUID
            private weak var page: AVPage?
            private let address: URL?
            private let document: String?

            init(id: UUID, page: AVPage?) {
                self.id = id
                self.page = page
                // Chromium can expose a provisional URL while still painting the old page.
                address = page?.url == page?.committedURL ? page?.url : nil
                document = page?.profileDocument
            }

            func matches(_ destination: URL, in current: AVPage?) -> Bool {
                guard let page, page === current, let document, !document.isEmpty else { return false }
                return address == destination && page.url == destination && page.committedURL == destination
                    && page.profileDocument == document
            }
        }

        private var mouse: Any?
        private var origin: Source?
        private var dragOrigin: Source?
        private let outline = CAShapeLayer()
        private var task: Task<Void, Never>?

        // Chromium may supply a drag source object instead of its NSView.
        // Remember which visible split received the initiating mouse down.
        func observe(_ canvas: FolioMetalView) {
            stop()
            guard canvas.window != nil, canvas.session.folioTabID != nil else { return }
            mouse = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
                [weak self, weak canvas] event in
                self?.origin = nil
                guard let self, let canvas, event.type == .leftMouseDown, event.window === canvas.window,
                    let store = canvas.session.browser
                else { return event }
                self.origin = store.visibleTabIDs.first { id in
                    guard let view = store.pages[id]?.nativeView, view.window === event.window,
                        !view.isHiddenOrHasHiddenAncestor
                    else { return false }
                    return view.visibleRect.contains(view.convert(event.locationInWindow, from: nil))
                }.map { Source(id: $0, page: store.pages[$0]) }
                return event
            }
        }

        func stop() {
            if let mouse { NSEvent.removeMonitor(mouse) }
            mouse = nil
            origin = nil
            dragOrigin = nil
            task?.cancel()
            task = nil
            outline.removeFromSuperlayer()
        }

        func highlight(_ active: Bool, in canvas: FolioMetalView) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            guard active else {
                dragOrigin = nil
                outline.removeFromSuperlayer()
                return
            }
            outline.path = CGPath(
                roundedRect: canvas.bounds.insetBy(dx: 5, dy: 5), cornerWidth: 12, cornerHeight: 12, transform: nil)
            outline.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.04).cgColor
            outline.lineWidth = 2
            outline.strokeColor = NSColor.controlAccentColor.cgColor
            canvas.layer?.addSublayer(outline)
        }

        func enter(_ drag: NSDraggingInfo, in canvas: FolioMetalView) -> NSDragOperation {
            enter(
                drag.draggingPasteboard, operations: drag.draggingSourceOperationMask, source: drag.draggingSource,
                in: canvas)
        }

        func enter(_ board: NSPasteboard, operations: NSDragOperation, source: Any?, in canvas: FolioMetalView)
            -> NSDragOperation
        {
            guard !canvas.session.importing, canvas.session.mediaDirectory != nil else { return [] }
            let url = Self.webURL(board)
            let operation: NSDragOperation = operations.contains(.copy) ? .copy : .link
            guard operations.contains(operation),
                url != nil || (operation == .copy && board.availableType(from: Self.images + [.fileURL]) != nil)
            else { return [] }
            // Bind the source before mouse-up. Chromium may give us a helper instead of a view.
            dragOrigin = origin
            if let store = canvas.session.browser, let source {
                if let view = source as? NSView {
                    if let id = store.visibleTabIDs.first(where: { id in
                        guard let host = store.pages[id]?.nativeView else { return false }
                        return view === host || view.isDescendant(of: host)
                    }), id != origin?.id {
                        dragOrigin = Source(id: id, page: store.pages[id])
                    }
                }
                if dragOrigin == nil, let url, let selected = store.selectedTab?.id, store.pages[selected]?.url == url {
                    dragOrigin = Source(id: selected, page: store.pages[selected])
                }
            }
            highlight(true, in: canvas)
            return operation
        }

        static func webURL(_ board: NSPasteboard) -> URL? {
            guard let raw = board.string(forType: .URL) ?? board.string(forType: .string) else { return nil }
            return FolioLinkCache.droppedURL(raw)
        }

        static func imageTypes(_ board: NSPasteboard) -> [NSPasteboard.PasteboardType] {
            let offered = board.types ?? []
            return images.filter(offered.contains)
                + offered.filter {
                    !images.contains($0) && UTType($0.rawValue)?.conforms(to: .image) == true
                }
        }

        static func payload(_ board: NSPasteboard) -> Payload? {
            let url = webURL(board)
            // A native copy can offer several representations. Snapshot usable bytes
            // before returning to AppKit, leaving thumbnail decoding to the import task.
            let formats = imageTypes(board)
            for (index, type) in formats.enumerated() {
                guard let bytes = board.data(forType: type), !bytes.isEmpty else { continue }
                if index + 1 < formats.count {
                    guard bytes.count <= FolioLinkCache.imageLimit,
                        let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                        CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete
                    else { continue }
                }
                return .image(bytes, url?.lastPathComponent ?? "Image")
            }
            if let url {
                return .web(url, board.string(forType: NSPasteboard.PasteboardType("public.url-name")) ?? "")
            }
            if let path = board.string(forType: .fileURL), let file = URL(string: path), file.isFileURL {
                return .file(file)
            }
            return nil
        }

        enum Payload {
            case image(Data, String)
            case file(URL)
            case web(URL, String)
        }

        func accept(_ drag: NSDraggingInfo, in canvas: FolioMetalView) -> Bool {
            accept(drag.draggingPasteboard, at: canvas.convert(drag.draggingLocation, from: nil), in: canvas)
        }

        func accept(_ board: NSPasteboard, at point: CGPoint, in canvas: FolioMetalView) -> Bool {
            let source = dragOrigin
            origin = nil
            highlight(false, in: canvas)
            guard let value = Self.payload(board) else { return false }
            return insert(value, from: source, at: point, in: canvas)
        }

        func insert(_ value: Payload, from source: Source?, at point: CGPoint, in canvas: FolioMetalView) -> Bool {
            let session = canvas.session
            guard !session.importing else { return false }
            if let store = session.browser, store.isPrivate || store.isSpaceLocked(store.space.id) { return false }
            canvas.finishTextEditing()
            session.navigation.stop()
            var world = [point.x, point.y].map(Double.init)
            guard aven_folio_world(session.handle, &world) else { return false }
            let center = CGPoint(x: world[0], y: world[1])
            canvas.activate()
            session.focusCanvas?()
            // Resolve playable URLs before a visible drag source can turn them into page cards.
            if case .web(let url, _) = value, let provider = FolioMedia.link(url.absoluteString) {
                return Self.place(provider, at: center, in: canvas)
            }
            guard let directory = session.mediaDirectory else { return false }
            let store = session.browser
            let space = store?.space.id
            let profile = source.flatMap { store?.profile(forTab: $0.id) } ?? store?.space.profileID
            if case .web = value {
                let card = FolioLoadingCard(center: center)
                card.position(in: canvas)
                canvas.addSubview(card)
                session.loadingCard = card
            }
            session.importing = true
            task = Task { [weak canvas] in
                defer {
                    session.loadingCard?.removeFromSuperview()
                    session.loadingCard = nil
                    session.importing = false
                }
                do {
                    let item: FolioMedia
                    switch value {
                    case .file(let file):
                        item = try await FolioMedia.store(file, in: directory)
                    case .image(let data, let name):
                        item = try await Task.detached {
                            try FolioLinkCache.image(data, name: name, in: directory)
                        }.value
                    case .web(let url, let label):
                        guard let store, !store.isPrivate, let space, let profile, store.space.id == space,
                            !store.isSpaceLocked(space), store.isProfileAccessible(profile)
                        else { throw URLError(.noPermissionsToReadFile) }
                        // A link on the page can point elsewhere. Only the destination may supply pixels.
                        @MainActor func capturePage() -> AVPage? {
                            guard let source, let tab = session.folioTabID,
                                let page = store.pages[source.id], source.matches(url, in: page),
                                store.visibleTabIDs.contains(tab), store.visibleTabIDs.contains(source.id),
                                store.profile(forTab: source.id) == profile, store.readerArticle?.tabID != source.id,
                                let window = canvas?.window, page.nativeView.window === window,
                                !page.nativeView.isHiddenOrHasHiddenAncestor, !page.screenshotViewport.isEmpty
                            else { return nil }
                            return page
                        }
                        let capture = capturePage()
                        let title = capture?.title ?? ""
                        let preview = await Self.capture(capture)
                        try Task.checkCancellation()
                        guard store.space.id == space, !store.isSpaceLocked(space), store.isProfileAccessible(profile)
                        else { return }
                        let valid = capture != nil && capturePage() === capture
                        let response = try? await store.fetchNetwork(
                            URLRequest(url: url, timeoutInterval: 20), profile: profile, space: space)
                        try Task.checkCancellation()
                        guard store.space.id == space, !store.isSpaceLocked(space), store.isProfileAccessible(profile)
                        else { return }
                        var artwork = valid ? preview : nil
                        let details = artwork == nil ? await FolioPagePreview.read(response) : nil
                        try Task.checkCancellation()
                        if artwork == nil,
                            let renderer = FolioPageSnapshot(
                                response,
                                fetch: { address in
                                    guard !store.isPrivate, store.space.id == space, !store.isSpaceLocked(space),
                                        store.isProfileAccessible(profile)
                                    else { throw CancellationError() }
                                    return try await store.fetchNetwork(
                                        URLRequest(url: address, timeoutInterval: 5), profile: profile, space: space,
                                        allowRedirects: false)
                                })
                        {
                            artwork = try? await renderer.render()
                        }
                        try Task.checkCancellation()
                        guard store.space.id == space, !store.isSpaceLocked(space), store.isProfileAccessible(profile)
                        else { return }
                        item = try await Self.cache(
                            url, title: valid && !title.isEmpty ? title : details?.title ?? label, preview: artwork,
                            response: response, summary: details?.summary, in: directory)
                    }
                    guard !Task.isCancelled, let canvas, canvas.session === session, store?.space.id == space
                    else { return }
                    Self.place(item, at: center, in: canvas)
                } catch {
                    if !Task.isCancelled {
                        session.mediaError = "Couldn’t add this item. " + error.localizedDescription
                    }
                }
            }
            return true
        }

        @discardableResult
        private static func place(_ item: FolioMedia, at center: CGPoint, in canvas: FolioMetalView) -> Bool {
            guard let data = try? JSONEncoder().encode(item) else { return false }
            canvas.session.tool = .select
            let count = canvas.session.status.count
            canvas.session.send(FolioDropMedia, at: center, text: String(decoding: data, as: UTF8.self))
            canvas.needsDisplay = true
            return canvas.session.status.count > count
        }

        private static func capture(_ page: AVPage?) async -> Data? {
            guard let page else { return nil }
            return await withCheckedContinuation { continuation in
                page.captureScreenshot(in: CGRect(x: 0, y: 0, width: 1, height: 1)) { image in
                    MainActor.assumeIsolated {
                        continuation.resume(returning: image.flatMap(FolioLinkCache.snapshot))
                    }
                }
            }
        }

        nonisolated static func cache(
            _ url: URL, title: String, preview: Data?, response: (Data, HTTPURLResponse)?, summary: String? = nil,
            in directory: URL
        ) async throws -> FolioMedia {
            guard FolioLinkCache.allowed(url) else { throw URLError(.unsupportedURL) }
            var body: Data?
            var mime: String?
            if let (data, headers) = response, (200..<300).contains(headers.statusCode),
                let final = headers.url, FolioLinkCache.allowed(final)
            {
                mime = headers.mimeType
                if mime?.hasPrefix("image/") == true {
                    return try FolioLinkCache.image(data, name: url.lastPathComponent, in: directory)
                }
                body = data
            }
            return try FolioLinkCache(url: url, preview: preview, response: body, mime: mime, summary: summary)
                .store(title: title, in: directory)
        }
    }
#endif
