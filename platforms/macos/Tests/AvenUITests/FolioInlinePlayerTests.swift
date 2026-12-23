#if AVEN_FOLIO
    import AppKit
    import CAvenFolio
    import WebKit
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioInlinePlayerTests: XCTestCase {
        private let links = [
            "https://open.spotify.com/track/31f9rGz7b2rjAv7tg10iSp",
            "https://music.apple.com/us/song/1441164589",
            "https://music.youtube.com/watch?v=xUNqsfFUwhY",
        ]

        // A large board fitted into the remaining width beside the Library.
        private func fittedCanvas() throws -> FolioMetalView {
            let session = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: session, activate: {})
            canvas.frame = CGRect(x: 0, y: 0, width: 480, height: 850)
            session.send(FolioSize, at: CGPoint(x: 480, y: 782))
            session.send(FolioRectangle, at: .zero)
            session.send(FolioMove, at: CGPoint(x: 1086, y: 1308))
            session.send(FolioCommit)
            session.perform(.fit)
            return canvas
        }

        func testRotatedPlayerFollowsCenterAcrossZoom() throws {
            let canvas = try fittedCanvas()
            defer { canvas.detach() }
            let session = canvas.session
            session.applyMedia(try XCTUnwrap(FolioMedia.link(links[0])))
            let id = try XCTUnwrap(session.status.selection)
            canvas.players.sync(in: canvas, load: false)
            let card = try XCTUnwrap(canvas.players.views[id])
            for (angle, zoom) in [(0.6, 0.4), (-0.3, 1.2), (1.7, 0.2), (0.0, 1.0)] {
                let rect = CGRect(x: 140, y: 290, width: 380 * zoom, height: 184 * zoom)
                card.position(rect, zoom: zoom, angle: angle)
                let point = card.convert(CGPoint(x: card.bounds.midX, y: card.bounds.midY), to: canvas)
                XCTAssertEqual(point.x, rect.midX, accuracy: 0.001)
                XCTAssertEqual(point.y, rect.midY, accuracy: 0.001)
                let edge = card.convert(CGPoint(x: card.bounds.maxX, y: card.bounds.midY), to: canvas)
                XCTAssertEqual(edge.x - point.x, cos(angle) * rect.width / 2, accuracy: 0.001)
                XCTAssertEqual(edge.y - point.y, sin(angle) * rect.width / 2, accuracy: 0.001)
            }
        }

        func testSpotifyOnFittedCanvas() throws {
            let canvas = try fittedCanvas()
            let session = canvas.session
            session.applyMedia(try XCTUnwrap(FolioMedia.link(links[0])))
            let id = try XCTUnwrap(session.status.selection)
            let frame = try XCTUnwrap(session.playerFrame(id))
            XCTAssertLessThan(frame.zoom, 0.6)
            canvas.players.sync(in: canvas, load: false)
            let card = try XCTUnwrap(canvas.players.views[id])
            XCTAssertEqual(card.frame, frame.rect)
            XCTAssertTrue(card.isDescendant(of: canvas))
            XCTAssertEqual(card.bounds.size, CGSize(width: 380, height: 184))
            XCTAssertEqual(card.convert(card.bounds, to: canvas).width, frame.rect.width, accuracy: 0.01)
            let center = CGPoint(x: card.frame.midX, y: card.frame.midY)
            let layout = card.bounds
            let drawing = session.drawing
            for factor in [2.0, 2, 0.25, 0.25, 4] {
                session.send(FolioZoom, at: center, scale: factor)
                canvas.players.sync(in: canvas, load: false)
                XCTAssertTrue(canvas.players.views[id] === card)
                XCTAssertEqual(card.frame, try XCTUnwrap(session.playerFrame(id)).rect)
                XCTAssertEqual(card.bounds, layout)
                XCTAssertEqual(card.frame.midX, center.x, accuracy: 0.01)
                XCTAssertEqual(card.frame.midY, center.y, accuracy: 0.01)
                XCTAssertEqual(session.drawing, drawing)
            }
            let reopened = FolioMetalView(session: try XCTUnwrap(FolioSession(session.drawing)), activate: {})
            reopened.frame = canvas.frame
            reopened.session.send(FolioSize, at: CGPoint(x: 480, y: 782))
            reopened.session.perform(.fit)
            reopened.players.sync(in: reopened, load: false)
            XCTAssertNotNil(reopened.players.views[id])
        }

        func testTrackpadPanCrossesSpotifyWithoutStealingClicks() throws {
            let canvas = try fittedCanvas()
            defer { canvas.detach() }
            let host = NSView(frame: canvas.frame)
            host.addSubview(canvas)
            let session = canvas.session
            session.applyMedia(try XCTUnwrap(FolioMedia.link(links[0])))
            let drawing = session.drawing
            canvas.players.sync(in: canvas, load: false)
            let card = try XCTUnwrap(canvas.players.views.values.first)
            // Exercise WebKit hit testing without contacting the service.
            let web = WKWebView(frame: card.bounds)
            card.addSubview(web)
            let start = card.frame
            let pointer = canvas.convert(CGPoint(x: start.minX - 6, y: start.midY), to: host)
            let scroll = try XCTUnwrap(
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -12, wheel3: 0))
            scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            for step in 1...15 {
                if step == 4 { scroll.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
                let event = try XCTUnwrap(NSEvent(cgEvent: scroll))
                let target = canvas.hitTest(pointer, event: event)
                guard target === canvas else { return XCTFail("Lost pan on delta \(step)") }
                target?.scrollWheel(with: event)
                canvas.players.sync(in: canvas, load: false)
                XCTAssertEqual(card.frame.minX, start.minX - CGFloat(step * 12), accuracy: 0.01)
                if step == 4 {
                    let click = try XCTUnwrap(
                        NSEvent.mouseEvent(
                            with: .leftMouseDown, location: pointer, modifierFlags: [], timestamp: 0,
                            windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                    let hit = try XCTUnwrap(canvas.hitTest(pointer, event: click))
                    XCTAssertTrue(hit === web || hit.isDescendant(of: web))
                }
            }
            XCTAssertLessThan(card.frame.maxX, start.minX - 6)
            XCTAssertTrue(canvas.players.views[card.id] === card)
            XCTAssertEqual(session.drawing, drawing)
        }

        func testInlineCardLifecycle() throws {
            let session = try XCTUnwrap(FolioSession())
            let view = FolioMetalView(session: session, activate: {})
            view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            let players = view.players
            func sync() { players.sync(in: view, load: false) }
            let song = try XCTUnwrap(FolioMedia.link(links[0]))
            session.applyMedia(song)
            let original = session.drawing
            let id = try XCTUnwrap(session.status.selection)
            sync()
            let card = try XCTUnwrap(players.views[id])
            XCTAssertEqual(card.frame, try XCTUnwrap(session.playerFrame(id)).rect)
            XCTAssertNil(session.mediaPanel)
            let before = card.frame
            session.send(FolioPan, at: CGPoint(x: 16, y: 20))
            sync()
            XCTAssertTrue(card === players.views[id])
            XCTAssertEqual(card.frame, before.offsetBy(dx: 16, dy: 20))
            let center = CGPoint(x: card.frame.midX, y: card.frame.midY)
            session.send(FolioZoom, at: center, scale: 1.5)
            sync()
            XCTAssertEqual(card.frame.width, before.width * 1.5)
            XCTAssertEqual(card.frame.midX, center.x)
            XCTAssertTrue(session.send(FolioBegin, at: center))
            session.send(FolioMove, at: CGPoint(x: center.x + 30, y: center.y))
            sync()
            XCTAssertEqual(card.frame.midX, center.x + 30, accuracy: 0.01)
            session.send(FolioCancel)
            card.hidePlayer()
            sync()
            XCTAssertNil(card.superview)
            XCTAssertTrue(players.views.isEmpty)
            session.openMedia()
            sync()
            XCTAssertNotNil(players.views[id])
            XCTAssertEqual(session.drawing, original)
            session.applyMedia(try XCTUnwrap(FolioMedia.link(links[1])))
            sync()
            XCTAssertNil(players.views[id])
            XCTAssertEqual(players.views.count, 1)
            session.perform(.undo)
            sync()
            XCTAssertNotNil(players.views[id])
            session.send(FolioPan, at: CGPoint(x: 2000, y: 0))
            sync()
            XCTAssertTrue(players.views.isEmpty)
            session.perform(.fit)
            sync()
            XCTAssertNotNil(players.views[id])
            view.detach()
            XCTAssertTrue(players.views.isEmpty)
        }

        private func captureSpotify(
            _ card: FolioInlinePlayer, _ web: WKWebView, _ image: NSImage, folder: String, factor: CGFloat
        ) throws {
            // The remote WebKit process isn't drawn by CALayer.render. Supply
            // its snapshot inside the real clipping layer for offscreen review.
            let host = try XCTUnwrap(card.layer)
            let clip = try XCTUnwrap(web.layer)
            let page = CALayer()
            page.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            page.frame = clip.bounds
            clip.addSublayer(page)
            defer { page.removeFromSuperlayer() }
            card.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let scale = 2 * factor
            let context = try XCTUnwrap(
                CGContext(
                    data: nil, width: Int(ceil(card.bounds.width * scale)),
                    height: Int(ceil(card.bounds.height * scale)),
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: CGFloat(context.height))
            context.scaleBy(x: scale, y: -scale)
            host.render(in: context)
            let result = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
            let seam = Int(web.frame.minY * scale)
            for x in [1, result.pixelsWide - 2] {
                let above = try XCTUnwrap(result.colorAt(x: x, y: seam - 2)?.usingColorSpace(.sRGB))
                let below = try XCTUnwrap(result.colorAt(x: x, y: seam + 1)?.usingColorSpace(.sRGB))
                XCTAssertEqual(below.redComponent, above.redComponent, accuracy: 0.02)
                XCTAssertEqual(below.greenComponent, above.greenComponent, accuracy: 0.02)
                XCTAssertEqual(below.blueComponent, above.blueComponent, accuracy: 0.02)
                XCTAssertEqual(below.alphaComponent, 1, accuracy: 0.02)
            }
            let png = try XCTUnwrap(result.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("join-\(factor).png"))
        }

        func testProviderPreviewLoads() async throws {
            guard let path = ProcessInfo.processInfo.environment["AVEN_FOLIO_PROVIDER_CHECK"] else {
                throw XCTSkip("Opt in to network preview checks with an output directory")
            }
            var canvases: [FolioMetalView] = []
            var cards: [FolioInlinePlayer] = []
            defer { canvases.forEach { $0.detach() } }
            for link in links {
                let canvas = try fittedCanvas()
                canvases.append(canvas)
                let session = canvas.session
                session.applyMedia(try XCTUnwrap(FolioMedia.link(link)))
                let id = try XCTUnwrap(session.status.selection)
                canvas.players.sync(in: canvas)
                let card = try XCTUnwrap(canvas.players.views[id])
                XCTAssertLessThan(card.frame.width, 200)
                cards.append(card)
            }
            for _ in 0..<120 {
                if cards.allSatisfy({ $0.subviews.compactMap { $0 as? WKWebView }.first?.alphaValue == 1 }) { break }
                try await Task.sleep(for: .milliseconds(200))
            }
            try await Task.sleep(for: .seconds(6))
            for card in cards {
                guard let web = card.subviews.compactMap({ $0 as? WKWebView }).first else {
                    XCTFail("Could not load " + card.item.kind.title)
                    continue
                }
                XCTAssertEqual(web.alphaValue, 1, card.item.kind.title)
                XCTAssertEqual(web.pageZoom, 1, accuracy: 0.001)
                XCTAssertGreaterThan(web.bounds.width, 280)
                let onPaper = web.convert(web.bounds, to: card.superview)
                XCTAssertEqual(onPaper.width, card.frame.width, accuracy: 0.01)
                XCTAssertEqual(onPaper.maxY, card.frame.maxY, accuracy: 0.01)
                XCTAssertEqual(web.url?.host, card.item.playerURL?.host)
                if card.item.kind == .apple {
                    let label = try XCTUnwrap(card.subviews.compactMap { $0 as? NSTextField }.first)
                    XCTAssertNotEqual(label.stringValue, card.item.kind.title)
                    XCTAssertTrue(card.subviews.contains { ($0 as? NSImageView)?.image != nil })
                }
                XCTAssertFalse(web.configuration.websiteDataStore.isPersistent)
                let header = CGRect(x: 0, y: 0, width: card.bounds.width, height: web.frame.minY)
                let bitmap = try XCTUnwrap(card.bitmapImageRepForCachingDisplay(in: header))
                card.cacheDisplay(in: header, to: bitmap)
                let headerData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try headerData.write(
                    to: URL(fileURLWithPath: path).appendingPathComponent(card.item.kind.rawValue + "-header.png"))
                let image = try await web.takeSnapshot(configuration: nil)
                let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let file = URL(fileURLWithPath: path).appendingPathComponent(card.item.kind.rawValue + ".png")
                try data.write(to: file)
                let viewport = web.bounds
                let playerFrame = web.frame
                XCTAssertFalse(web.allowsMagnification)
                for factor in [1.0, 1.1, 2.0, 0.38] {
                    let frame = CGRect(
                        x: 0, y: 0, width: CGFloat(card.item.width) * factor,
                        height: CGFloat(card.item.height) * factor)
                    card.position(frame, zoom: factor)
                    XCTAssertEqual(web.pageZoom, 1, accuracy: 0.001)
                    XCTAssertEqual(web.magnification, 1, accuracy: 0.001)
                    XCTAssertEqual(web.bounds, viewport)
                    XCTAssertEqual(web.frame, playerFrame)
                    let scaled = web.convert(web.bounds, to: card.superview)
                    XCTAssertEqual(scaled.width, frame.width, accuracy: 0.01)
                    XCTAssertEqual(scaled.height, viewport.height * factor, accuracy: 0.01)
                    XCTAssertEqual(scaled.maxY, frame.maxY, accuracy: 0.01)
                    if card.item.kind == .spotify {
                        let layer = try XCTUnwrap(web.layer)
                        XCTAssertTrue(layer.masksToBounds)
                        XCTAssertEqual(layer.cornerRadius, 14 * web.pageZoom, accuracy: 0.01)
                        if factor <= 1.1 {
                            try captureSpotify(card, web, image, folder: path, factor: factor)
                        }
                    }
                }
                print("Preview:", card.item.kind.title, web.url?.host ?? "unavailable", web.title ?? "untitled")
            }
        }
    }
#endif
