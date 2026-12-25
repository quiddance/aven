#if AVEN_FOLIO
    import AppKit
    import AvenKit
    import CAvenFolio
    import SwiftUI
    import XCTest

    @testable import AvenUI

    final class FolioCanvasTests: XCTestCase {
        @MainActor
        func testDelayedImportCannotOverwriteNewerDrawing() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("state.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let original = try XCTUnwrap(FolioSession()).drawing + Data([0x20])
            let id = try library.create(drawing: original)
            let entry = try XCTUnwrap(library.entry(id))
            let editor = try XCTUnwrap(FolioSession(entry.drawing))
            XCTAssertNotEqual(editor.drawing, entry.drawing)
            var notifications = 0
            editor.bindDrawing(to: library, entry: entry) { notifications += 1 }
            func page(_ text: String) -> Data {
                Data(
                    #"""
                    {"version":1,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[10,20],"size":[160,100]}],"connectors":[]},"notes":{"7":"\#(text)"}}
                    """#.utf8)
            }
            editor.save?(page("local edit"))
            editor.save?(page("second edit"))
            let newer = page("replacement drawing")
            library.update(id, drawing: newer)
            editor.save?(page("late import"))
            XCTAssertEqual(library.entry(id)?.drawing, newer)
            XCTAssertTrue(library.unsaved.isEmpty)
            let file = library.directory.appendingPathComponent(id.uuidString + ".folio")
            let saved = try JSONDecoder().decode(FolioLibrary.Entry.self, from: Data(contentsOf: file))
            XCTAssertEqual(saved.drawing, newer)
            XCTAssertNotNil(FolioSession(saved.drawing))
            XCTAssertEqual(notifications, 2)
            let stale = try XCTUnwrap(FolioSession(saved.drawing))
            stale.bindDrawing(to: library, entry: saved) { notifications += 1 }
            stale.importing = true
            XCTAssertFalse(FolioSession.prepareForLibraryAction(id, in: library))
            stale.importing = false
            XCTAssertTrue(FolioSession.prepareForLibraryAction(id, in: library))
            try store.trashFolio(id)
            try library.restore(id)
            stale.save?(page("before trash"))
            XCTAssertEqual(library.entry(id)?.drawing, newer)
            XCTAssertEqual(notifications, 2)
        }

        @MainActor
        func testEditorMountsToRightOfLibraryWithoutWindow() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("state.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let session = try XCTUnwrap(FolioSession())
            let id = try library.create(drawing: session.drawing)
            store.librarySection = .folios
            store.selectedFolioID = id
            let host = NSHostingView(rootView: AvenView(store: store, promptWindow: { nil }))
            host.frame = NSRect(x: 0, y: 0, width: 1120, height: 720)
            func findCanvas(_ view: NSView) -> FolioMetalView? {
                if let view = view as? FolioMetalView { return view }
                for child in view.subviews {
                    if let result = findCanvas(child) { return result }
                }
                return nil
            }
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(30))
            }
            let canvas = try XCTUnwrap(findCanvas(host))
            let frame = canvas.convert(canvas.bounds, to: host)
            XCTAssertGreaterThan(frame.minX, 250)
            XCTAssertGreaterThan(frame.width, 550)
            XCTAssertGreaterThan(frame.height, 420)
            canvas.display()
            let metal = try XCTUnwrap(canvas.layer?.sublayers?.compactMap { $0 as? CAMetalLayer }.first)
            XCTAssertEqual(metal.frame.size, canvas.bounds.size)
            XCTAssertGreaterThan(metal.drawableSize.width, 550)
            XCTAssertTrue(store.openFolio(id, split: false))
            for _ in 0..<12 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(35))
            }
            let promoted = try XCTUnwrap(findCanvas(host))
            XCTAssertGreaterThan(promoted.bounds.width, 550)
            let other = try library.create(drawing: session.drawing)
            store.showCommandBar(addingSplit: true)
            XCTAssertTrue(store.openFolio(other, split: true))
            for _ in 0..<12 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(35))
            }
            func countCanvases(_ view: NSView) -> Int {
                if view is FolioMetalView {
                    return view.bounds.width > 200 ? 1 : 0
                }
                return view.subviews.reduce(0) { $0 + countCanvases($1) }
            }
            XCTAssertEqual(countCanvases(host), 2)
            #if AVEN_FOLIO_EIDOS
                if FolioToolbar.defaultEidos {
                    func palettes(_ view: NSView) -> [FolioPaletteView] {
                        if let palette = view as? FolioPaletteView { return [palette] }
                        return view.subviews.flatMap(palettes)
                    }
                    let mounted = palettes(host)
                    XCTAssertEqual(mounted.count, 2)
                    for palette in mounted {
                        let frames = try FolioGroup.allCases.map { group in
                            let button = try XCTUnwrap(palette.control(group))
                            return button.convert(button.bounds, to: palette)
                        }
                        XCTAssertTrue(frames.allSatisfy { palette.bounds.contains($0) && $0.width == 36 })
                    }
                }
            #endif
        }

        @MainActor
        func testNativeEditingAndReopenWithoutWindow() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let state = root.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state, monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let session = try XCTUnwrap(FolioSession())
            let id = try library.create(drawing: session.drawing)
            let rows = CommandBar.insertingFolios(library.entries, in: [.destination(.navigation), .browse("")])
            XCTAssertEqual(rows, [.destination(.navigation), .folio(id, "Untitled Folio"), .browse("")])
            session.save = { library.update(id, drawing: $0) }
            session.send(FolioNote)
            session.send(FolioText, text: "Aven • თბილისი")
            let start = session.drawing
            XCTAssertTrue(session.send(FolioBegin, at: CGPoint(x: 400, y: 300)))
            session.send(FolioMove, at: CGPoint(x: 140, y: 90))
            XCTAssertEqual(start, library.entry(id)?.drawing)
            session.send(FolioCommit)
            XCTAssertNotEqual(start, session.drawing)
            session.send(FolioCard)
            session.send(FolioConnect, at: CGPoint(x: 140, y: 90))
            let saved = session.drawing
            XCTAssertNotNil(session.status.link)
            session.send(FolioDelete)
            XCTAssertEqual(session.status.count, 2)
            session.send(FolioUndo)
            XCTAssertEqual(session.drawing, saved)
            session.send(FolioRedo)
            session.send(FolioUndo)
            XCTAssertTrue(session.send(FolioBegin, at: CGPoint(x: 140, y: 90)))
            session.send(FolioCancel)
            session.send(FolioDelete)
            XCTAssertEqual(session.status.count, 1)
            session.send(FolioUndo)
            XCTAssertEqual(session.drawing, saved)
            let reopened = AvenStore(engine: nil, stateURL: state, monitorDownloadFiles: false)
            defer { reopened.shutdown() }
            reopened.folios?.load()
            let restored = try XCTUnwrap(FolioSession(try XCTUnwrap(reopened.folios?.entry(id)?.drawing)))
            XCTAssertEqual(restored.drawing, saved)
            XCTAssertTrue(restored.send(FolioBegin, at: CGPoint(x: 140, y: 90)))
            XCTAssertEqual(restored.status.text, "Aven • თბილისი")
            XCTAssertNil(FolioSession(Data("invalid".utf8)))
        }

        @MainActor
        func testMetalLayerRendersAndResizesWithoutWindow() async throws {
            let session = try XCTUnwrap(FolioSession())
            session.send(FolioNote)
            session.send(FolioText, text: "Native note")
            session.send(FolioCard)
            let layer = CAMetalLayer()
            let surface = try XCTUnwrap(aven_folio_attach(1, nil, Unmanaged.passUnretained(layer).toOpaque()))
            defer { aven_folio_detach(surface) }
            for size: UInt16 in [800, 1200] {
                layer.frame = CGRect(x: 0, y: 0, width: Int(size), height: 650)
                XCTAssertTrue(aven_folio_draw(session.handle, surface, size, 650, 1))
            }
            withExtendedLifetime(layer) {}
        }
    }
#endif
