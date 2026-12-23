#if AVEN_FOLIO
    import AppKit
    import AVKit
    import AvenKit
    import CAvenFolio
    import SwiftUI
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioMediaTests: XCTestCase {
        func testRecentColors() throws {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            for i in 1...10 { FolioRecentColors.record(i, in: defaults) }
            FolioRecentColors.record(8, in: defaults)
            XCTAssertEqual(FolioRecentColors.read(defaults), [8, 10, 9, 7, 6, 5, 4, 3])
        }

        func testProviderRouting() throws {
            let cases: [(String, FolioMedia.Kind, String)] = [
                ("https://youtu.be/abcdefghijk?si=discard", .youtube, "https://www.youtube.com/embed/abcdefghijk"),
                (
                    "https://music.youtube.com/watch?v=abcdefghijk&list=discard", .music,
                    "https://www.youtube.com/embed/abcdefghijk"
                ),
                (
                    "https://music.youtube.com/playlist?list=PL123", .music,
                    "https://www.youtube.com/embed/videoseries?list=PL123"
                ),
                (
                    "https://open.spotify.com/track/0123456789012345678901?si=discard", .spotify,
                    "https://open.spotify.com/embed/track/0123456789012345678901"
                ),
                (
                    "https://music.apple.com/us/album/name/12345?i=98765&at=discard", .apple,
                    "https://embed.music.apple.com/us/album/name/12345?i=98765"
                ),
            ]
            let s = try XCTUnwrap(FolioSession())
            for (link, kind, player) in cases {
                let item = try XCTUnwrap(FolioMedia.link(link))
                XCTAssertEqual(item.kind, kind)
                XCTAssertEqual(item.playerURL?.absoluteString, player)
                XCTAssertFalse(item.source.contains("discard"))
                s.applyMedia(item)
                XCTAssertEqual(s.selectedMedia, item)
                XCTAssertNil(s.failure)
            }
            let reopened = try XCTUnwrap(FolioSession(s.drawing))
            XCTAssertEqual(reopened.status.media, s.status.media)
            for value in [
                "https://youtube.com.example.org/watch?v=abcdefghijk", "http://youtu.be/abcdefghijk",
                "https://user@music.apple.com/us/song/1234", "https://example.com", "file:///tmp/movie.mov",
                "https://open.spotify.com/track/abc", "https://www.youtube.com/watch?v=/invalid",
            ] {
                XCTAssertNil(FolioMedia.link(value))
            }
        }

        func testPlayButtonTracksZoomAndDrag() throws {
            let session = try XCTUnwrap(FolioSession())
            let view = FolioMetalView(session: session, activate: {})
            view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
            let item = try XCTUnwrap(FolioMedia.link("https://www.youtube.com/watch?v=abcdefghijk"))
            session.applyMedia(item)
            let anchor = CGPoint(x: 400, y: 292)
            XCTAssertTrue(session.playHit(anchor))
            session.send(FolioZoom, at: anchor, scale: 2)
            session.send(FolioBegin, at: anchor)
            session.send(FolioCancel)
            XCTAssertTrue(session.playHit(CGPoint(x: 440, y: 292)))
            XCTAssertFalse(session.playHit(CGPoint(x: 470, y: 292)))
            let before = session.drawing
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let click = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: view.convert(anchor, to: nil), modifierFlags: [], timestamp: 0,
                        windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                if type == .leftMouseDown { view.mouseDown(with: click) } else { view.mouseUp(with: click) }
            }
            XCTAssertNil(session.mediaPanel)
            XCTAssertTrue(session.wantsPlayer(try XCTUnwrap(session.status.selection), item: item))
            XCTAssertEqual(session.drawing, before)
        }

        func testCropGeometry() {
            let base = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            for grip in 0...8 {
                let r = FolioCropView.adjusted(base, handle: grip, delta: CGSize(width: 5, height: -2))
                XCTAssertGreaterThan(r.width, 0)
                XCTAssertGreaterThan(r.height, 0)
                XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(r))
            }
            var item = FolioMedia(kind: .image, source: "x", name: "x", width: 420, height: 210)
            item.cropRect = CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.25)
            let original = item
            for _ in 0..<4 { item.rotate(clockwise: true) }
            XCTAssertEqual(item, original)
            item.mirror()
            item.rotate(clockwise: true)
            XCTAssertEqual(item.turns, 3)
            item.rotate(clockwise: false)
            item.mirror()
            XCTAssertEqual(item, original)
        }

        func testFileImportAndHistory() async throws {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }
            let s = try XCTUnwrap(FolioSession())
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let id = try library.create(drawing: s.drawing)
            s.mediaDirectory = library.mediaDirectory(id)
            s.save = { library.update(id, drawing: $0) }
            let imageURL = root.appendingPathComponent("original.png")
            let image = NSImage(size: NSSize(width: 240, height: 160), flipped: false) { rect in
                NSColor.systemBlue.setFill()
                rect.fill()
                return true
            }
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let bytes = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try bytes.write(to: imageURL)
            await s.importMedia(imageURL)
            XCTAssertNil(s.mediaError)
            try fm.removeItem(at: imageURL)
            var item = try XCTUnwrap(s.selectedMedia)
            XCTAssertEqual(item.kind, .image)
            let copy = try XCTUnwrap(item.file(in: s.mediaDirectory))
            XCTAssertEqual(try Data(contentsOf: copy), bytes)
            XCTAssertFalse(String(decoding: s.drawing, as: UTF8.self).contains(root.path))
            let original = s.drawing
            item.cropRect = CGRect(x: 0.1, y: 0.2, width: 0.75, height: 0.4)
            item.rotate(clockwise: true)
            item.mirror()
            item.width = 123
            item.height = 200
            s.applyMedia(item, id: try XCTUnwrap(s.status.selection))
            XCTAssertEqual(s.selectedMedia, item)
            let changed = s.drawing
            XCTAssertNotEqual(original, changed)
            s.perform(.undo)
            XCTAssertEqual(s.drawing, original)
            s.perform(.redo)
            XCTAssertEqual(s.drawing, changed)
            let reopened = try XCTUnwrap(FolioSession(try XCTUnwrap(library.entry(id)).drawing))
            XCTAssertEqual(reopened.status.media["1"], item)
            XCTAssertEqual(try Data(contentsOf: copy), bytes)
            XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 300, y: 250)))
            reopened.send(FolioCancel)
            reopened.perform(.delete)
            XCTAssertTrue(reopened.status.media.isEmpty)
            reopened.perform(.undo)
            XCTAssertEqual(reopened.drawing, changed)
            XCTAssertNil(s.failure)
        }

        func testLocalPlaybackFixturesAndPosters() async throws {
            guard let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] else {
                throw XCTSkip("Optional AV fixtures")
            }
            let location = URL(fileURLWithPath: folder)
            let files = location.appendingPathComponent("fixtures")
            guard FileManager.default.fileExists(atPath: files.appendingPathComponent("sample.mp4").path) else {
                throw XCTSkip("Optional AV fixtures")
            }
            let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
                UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let session = try XCTUnwrap(FolioSession())
            session.mediaDirectory = root
            for (name, kind) in [("sample.mp4", FolioMedia.Kind.video), ("sample.m4a", .audio), ("sample.png", .image)]
            {
                let file = files.appendingPathComponent(name)
                await session.importMedia(file)
                XCTAssertNil(session.mediaError)
                let media = try XCTUnwrap(session.selectedMedia)
                XCTAssertEqual(media.kind, kind)
                let stored = try XCTUnwrap(media.file(in: root))
                XCTAssertEqual(try Data(contentsOf: stored), try Data(contentsOf: file))
                let pixels = await FolioPixels.decode(media, file: stored)
                let result = try XCTUnwrap(pixels ?? FolioPixels.poster(media, missing: false))
                XCTAssertEqual(result.bytes.count, result.width * result.height * 4)
                if kind != .audio { XCTAssertNotNil(pixels) }
                session.openMedia()
                if kind == .image {
                    XCTAssertNotNil(session.mediaPanel)
                    session.mediaPanel = nil
                } else {
                    XCTAssertNil(session.mediaPanel)
                    let id = try XCTUnwrap(session.status.selection)
                    XCTAssertEqual(session.localPlayerID, id)
                    let canvas = FolioMetalView(session: session, activate: {})
                    canvas.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
                    canvas.players.sync(in: canvas)
                    let card = try XCTUnwrap(canvas.players.views[id])
                    let player = try XCTUnwrap(card.subviews.compactMap { $0 as? AVPlayerView }.first)
                    XCTAssertNotNil(player.player)
                    session.hidePlayer(id)
                    canvas.players.sync(in: canvas)
                    XCTAssertNil(player.player)
                    XCTAssertNil(card.superview)
                }
            }
            let reopened = try XCTUnwrap(FolioSession(session.drawing))
            XCTAssertEqual(reopened.status.media.count, 3)
            XCTAssertTrue(reopened.status.media.values.allSatisfy { $0.file(in: root) != nil })
            let image = try XCTUnwrap(FolioMedia.readImage(files.appendingPathComponent("sample.png")))
            var item = try XCTUnwrap(session.selectedMedia)
            item.crop = [0.1, 0.1, 0.65, 0.75]
            let host = NSHostingView(
                rootView: FolioCropView(image: image, item: .constant(item)).padding(18).background(.black))
            host.frame = NSRect(x: 0, y: 0, width: 520, height: 330)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: location.appendingPathComponent("crop.png"))
        }
    }
#endif
