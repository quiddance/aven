#if AVEN_FOLIO
    import AppKit
    import AvenKit
    import CAvenFolio
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioDropTests: XCTestCase {
        private func picture() throws -> Data {
            let image = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 32, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0))
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }

        func testViewportRequiresTheSameCommittedDocumentThroughoutTheDrag() throws {
            let id = UUID()
            let page = QuickViewTestPage(id.uuidString)
            let destination = try XCTUnwrap(URL(string: "https://example.org/article"))
            page.url = destination
            page.committedURLOverride = URL(string: "https://example.org/index")
            let pending = FolioDrop.Source(id: id, page: page)
            XCTAssertFalse(pending.matches(destination, in: page))
            page.committedURLOverride = nil
            XCTAssertFalse(pending.matches(destination, in: page))

            let committed = FolioDrop.Source(id: id, page: page)
            XCTAssertTrue(committed.matches(destination, in: page))
            page.url = URL(string: "https://example.org/article#next")
            XCTAssertFalse(committed.matches(destination, in: page))
            page.url = destination
            page.profileDocument = "replacement"
            XCTAssertFalse(committed.matches(destination, in: page))
        }

        func testPageArtworkCoversWideAndTallCards() throws {
            let url = try XCTUnwrap(URL(string: "https://example.org/"))
            for (w, h) in [(20, 100), (100, 20)] {
                let image = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                        bytesPerRow: 0, bitsPerPixel: 0))
                let bytes = try XCTUnwrap(image.bitmapData)
                for y in 0..<h {
                    for x in 0..<w {
                        let i = y * image.bytesPerRow + x * 4
                        // Blue ends should fall outside every centered cover crop.
                        let axis = w > h ? x : y
                        let end = axis < 10 || axis >= 90
                        bytes[i] = end ? 0 : 255
                        bytes[i + 1] = 0
                        bytes[i + 2] = end ? 255 : 0
                        bytes[i + 3] = 255
                    }
                }
                let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                let link = FolioLinkCache(url: url, preview: data, response: nil, mime: nil)
                for (width, height) in [(368, 282), (700, 282), (368, 650)] {
                    let card = FolioMedia(kind: .page, source: "page", name: "Page", width: width, height: height)
                    let pixels = try XCTUnwrap(link.poster(card))
                    XCTAssertEqual(pixels.width, width * 2, accuracy: 1)
                    XCTAssertEqual(pixels.height, height * 2, accuracy: 1)
                    for x in [44, pixels.width / 2, pixels.width - 44] {
                        for y in [12, (height - 76) * 2 - 12] {
                            let offset = (y * pixels.width + x) * 4
                            XCTAssertGreaterThan(pixels.bytes[offset], 220)
                            XCTAssertLessThan(pixels.bytes[offset + 1], 30)
                        }
                    }
                    // The image must stop at the caption, even when cropped vertically.
                    let footer = ((pixels.height - 10) * pixels.width + pixels.width / 2) * 4
                    XCTAssertGreaterThan(pixels.bytes[footer + 1], 220)
                }
            }
        }

        func testPasteboardPrefersImageAndRejectsNonWebLinks() throws {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            for text in ["javascript:alert(1)", "file:///tmp/file", "https://user:pass@example.org/", "plain text"] {
                board.clearContents()
                board.setString(text, forType: .string)
                XCTAssertNil(FolioDrop.payload(board))
            }
            board.clearContents()
            board.setString("https://example.org/test", forType: .URL)
            guard case .web(let url, _) = FolioDrop.payload(board) else { return XCTFail("Missing URL") }
            XCTAssertEqual(url.host, "example.org")
            let png = try picture()
            board.setData(png, forType: .png)
            guard case .image(let data, _) = FolioDrop.payload(board) else { return XCTFail("Missing pixels") }
            XCTAssertEqual(data, png)
        }

        func testPasteMacImagesIntoLocalFolio() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let session = try XCTUnwrap(FolioSession())
            session.mediaDirectory = root
            let canvas = FolioMetalView(session: session, activate: {})
            defer { canvas.detach() }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let png = try picture()
            let image = try XCTUnwrap(NSImage(data: png))
            let tiff = try XCTUnwrap(image.tiffRepresentation)
            for format in ["PNG", "TIFF", "AppKit", "fallback", "generic"] {
                board.clearContents()
                switch format {
                case "PNG": board.setData(png, forType: .png)
                case "TIFF": board.setData(tiff, forType: .tiff)
                case "AppKit": XCTAssertTrue(board.writeObjects([image]))
                case "fallback":
                    board.setData(Data([1, 2, 3]), forType: .png)
                    board.setData(tiff, forType: .tiff)
                default: board.setData(png, forType: .init("public.image"))
                }
                XCTAssertTrue(canvas.pasteContent(from: board), format)
                board.clearContents()
                for _ in 0..<200 where session.importing { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertNil(session.mediaError, format)
                let item = try XCTUnwrap(session.selectedMedia, format)
                XCTAssertEqual(item.kind, .image)
                let file = try XCTUnwrap(item.file(in: root))
                let pixels = await FolioPixels.decode(item, file: file)
                XCTAssertNotNil(pixels, format)
                XCTAssertEqual(FolioSession(session.drawing)?.status.media.values.first, item)
                session.send(FolioUndo)
                XCTAssertEqual(session.status.count, 0)
            }
        }

        func testPasteProvidersAndPlainTextOnlyOnEmptySelection() throws {
            let session = try XCTUnwrap(FolioSession())
            let canvas = FolioMetalView(session: session, activate: {})
            defer { canvas.detach() }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            XCTAssertTrue(canvas.responds(to: NSSelectorFromString("paste:")))
            for (address, kind) in [
                (" https://youtu.be/abcdefghijk?si=discard\n", FolioMedia.Kind.youtube),
                ("music.youtube.com/watch?v=abcdefghijk", .music),
                ("https://open.spotify.com/track/0123456789012345678901?si=abc", .spotify),
                ("https://music.apple.com/us/album/name/12345?i=98765", .apple),
            ] {
                board.clearContents()
                board.setString(address, forType: .string)
                XCTAssertTrue(canvas.pasteContent(from: board))
                let pasted = try XCTUnwrap(session.selectedMedia)
                XCTAssertEqual(pasted.kind, kind)
                XCTAssertFalse(canvas.pasteContent(from: board))
                session.send(FolioUndo)
                board.clearContents()
                board.setString(address, forType: .URL)
                XCTAssertTrue(canvas.drop.accept(board, at: CGPoint(x: 90, y: 110), in: canvas))
                XCTAssertEqual(session.selectedMedia, pasted)
                session.send(FolioUndo)
                XCTAssertEqual(session.status.count, 0)
            }
            board.clearContents()
            board.setString("https://example.org/ plus more\r\nLine 2", forType: .string)
            XCTAssertTrue(canvas.pasteContent(from: board))
            XCTAssertTrue(session.status.plain)
            XCTAssertEqual(session.status.text, "https://example.org/ plus more\nLine 2")
            session.send(FolioUndo)
            XCTAssertEqual(session.status.count, 0)
            session.importing = true
            XCTAssertFalse(canvas.pasteContent(from: board))
        }

        func testDetachDiscardsLoadingCardWithoutAddingMedia() async throws {
            let session = try XCTUnwrap(FolioSession())
            session.mediaDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let canvas = FolioMetalView(session: session, activate: {})
            let url = try XCTUnwrap(URL(string: "https://example.org/"))
            let center = CGPoint(x: 212, y: 180)
            XCTAssertTrue(canvas.drop.insert(.web(url, ""), from: nil, at: center, in: canvas))
            let card = try XCTUnwrap(session.loadingCard)
            XCTAssertEqual(card.frame.midX, center.x, accuracy: 0.01)
            XCTAssertEqual(card.frame.midY, center.y, accuracy: 0.01)
            XCTAssertNil(card.hitTest(center))
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertNil(card.layer?.animation(forKey: "loading"))
            }
            canvas.detach()
            for _ in 0..<50 where session.importing { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(session.importing)
            XCTAssertNil(session.loadingCard)
            XCTAssertNil(card.superview)
            XCTAssertEqual(session.status.count, 0)
            XCTAssertNil(session.mediaError)
        }

        func testDestinationRendersStylesWithoutScriptsOrSocialArtwork() async throws {
            let url = try XCTUnwrap(URL(string: "https://example.org:8443/notes"))
            let headers = try XCTUnwrap(
                HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["Content-Type": "text/html"]))
            let html = """
                <!doctype html><meta property="og:image" content="/poster.png">
                <link rel="stylesheet" href="https://example.org:8443/theme.css">
                <body><main>Field notes</main><script>document.body.innerHTML = ""</script></body>
                """
            var requests: [URL] = []
            let snapshot = try XCTUnwrap(
                FolioPageSnapshot((Data(html.utf8), headers)) { target in
                    requests.append(target)
                    let css = """
                        body{margin:0;background:#fff}
                        main{height:340px;padding:70px;background:#184741;color:white;font:64px Georgia}
                        """
                    let response = try XCTUnwrap(
                        HTTPURLResponse(
                            url: target, statusCode: 200, httpVersion: nil,
                            headerFields: ["Content-Type": "text/css"]))
                    return (Data(css.utf8), response)
                })
            let result = try await snapshot.render()
            XCTAssertEqual(requests.map(\.absoluteString), ["https://example.org:8443/theme.css"])
            let data = try XCTUnwrap(result)
            let frame = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertGreaterThan(frame.pixelsWide, 1024)
            let sample = try XCTUnwrap(
                frame.colorAt(x: frame.pixelsWide / 2, y: frame.pixelsHigh / 3)?.usingColorSpace(.sRGB))
            XCTAssertLessThan(sample.redComponent, 0.2)
            XCTAssertGreaterThan(sample.greenComponent, 0.2)
        }

        func testEmptyDestinationFallsBackToText() async throws {
            let url = try XCTUnwrap(URL(string: "https://example.org/"))
            let headers = try XCTUnwrap(
                HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"]))
            let html = "<script>document.body.innerHTML = 'Active'</script>"
            let renderer = try XCTUnwrap(
                FolioPageSnapshot((Data(html.utf8), headers)) { _ in
                    XCTFail("Unexpected asset request")
                    throw URLError(.badURL)
                })
            let preview = try await renderer.render()
            XCTAssertNil(preview)
        }

        func testPasteHTMLPreviewMetadata() async throws {
            let url = try XCTUnwrap(URL(string: "https://example.org/posts/page"))
            let response = try XCTUnwrap(
                HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["Content-Type": "text/html; charset=utf-8"]))
            let html = """
                <!DOCTYPE html><html><head><title>Fallback</title>
                <meta content="Art &amp; Design" property="og:title">
                <meta name="description" content="The   exhibit">
                <meta property="og:image" content="../art.png">
                </head><body><script>doNothing()</script></body></html>
                """
            let page = await FolioPagePreview.read((Data(html.utf8), response))
            XCTAssertEqual(page?.title, "Art & Design")
            XCTAssertEqual(page?.summary, "The exhibit")
            let renderer = try XCTUnwrap(
                FolioPageSnapshot((Data(html.utf8), response)) { _ in
                    throw URLError(.unsupportedURL)
                })
            let asset = try XCTUnwrap(URL(string: "aven-folio-page://example.org/theme.css"))
            XCTAssertEqual(renderer.resource(asset)?.absoluteString, "https://example.org/theme.css")
            for path in [
                "file:///tmp/a", "data:image/svg+xml,abc", "http://example.org/a.png",
                "aven-folio-page://u:p@example.org/a", "aven-folio-page://other.org/a",
                "aven-folio-page://example.org:1234/a",
            ] {
                XCTAssertNil(renderer.resource(try XCTUnwrap(URL(string: path))))
            }
        }

        func testCacheAndReopenWithoutNetwork() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = try XCTUnwrap(URL(string: "https://example.org/post"))
            let png = try picture()
            let html = Data("<title>Test</title>".utf8)
            func response(_ type: String) throws -> HTTPURLResponse {
                try XCTUnwrap(
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": type]))
            }
            let page = try await FolioDrop.cache(
                url, title: "Favorite", preview: png,
                response: (html, try response("text/html")), in: root)
            let image = try await FolioDrop.cache(
                url, title: "", preview: nil,
                response: (png, try response("image/png")), in: root)
            XCTAssertEqual(page.kind, .page)
            XCTAssertEqual(image.kind, .image)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(image.file(in: root))), png)
            let session = try XCTUnwrap(FolioSession())
            for item in [page, image] {
                let data = try JSONEncoder().encode(item)
                session.send(FolioDropMedia, at: CGPoint(x: 320, y: 240), text: String(decoding: data, as: UTF8.self))
                XCTAssertEqual(session.selectedMedia, item)
            }
            let reopened = try XCTUnwrap(FolioSession(session.drawing))
            let cached = try XCTUnwrap(reopened.status.media["1"])
            let file = try XCTUnwrap(cached.file(in: root))
            let saved = try XCTUnwrap(FolioLinkCache.read(file))
            XCTAssertEqual(saved.url, url)
            XCTAssertEqual(saved.preview, png)
            XCTAssertEqual(saved.response, html)
            XCTAssertFalse(reopened.wantsPlayer(1, item: cached))
            let pixels = await FolioPixels.decode(cached, file: file)
            XCTAssertNotNil(pixels)
            session.send(FolioUndo)
            XCTAssertEqual(session.status.count, 1)
            session.send(FolioRedo)
            XCTAssertEqual(session.status.count, 2)
        }
    }
#endif
