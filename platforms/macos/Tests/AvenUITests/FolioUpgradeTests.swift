#if AVEN_FOLIO
    import CAvenFolio
    import XCTest

    @testable import AvenKit
    @testable import AvenUI

    final class FolioUpgradeTests: XCTestCase {
        @MainActor
        func testPreviewFileSurvivesFirstEditAndRecovery() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let workspace = root.appendingPathComponent("state.json")
            let id = UUID()
            // The preview at abed486f wrote this envelope before the file library existed.
            // Keep the fixture independent of the current encoder and its defaults.
            let directory = workspace.appendingPathExtension("folios")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(id.uuidString + ".folio")
            let page = Data(
                """
                {"version":1,"drawing":{"version":1,"rectangles":[
                  {"id":7,"origin":[10,20],"size":[160,100]}
                ],"connectors":[]},"notes":{"7":"თბილისი"}}
                """.utf8)
            let original = try JSONSerialization.data(withJSONObject: [
                "version": 1, "id": id.uuidString, "title": "Trip", "modified": 700_000_000,
                "drawing": page.base64EncodedString(),
            ])
            try original.write(to: file)

            let library = FolioLibrary(workspace: workspace)
            library.load()
            let entry = try XCTUnwrap(library.entry(id))
            let editor = try XCTUnwrap(FolioSession(entry.drawing))
            editor.bindDrawing(to: library, entry: entry) {}
            XCTAssertEqual(try Data(contentsOf: file), original)
            editor.send(FolioNote)
            XCTAssertNil(editor.failure)
            XCTAssertEqual(editor.status.count, 2)
            XCTAssertNil(library.failure)
            XCTAssertTrue(library.unsaved.isEmpty)

            let reopened = FolioLibrary(workspace: workspace)
            reopened.load()
            let saved = try XCTUnwrap(reopened.entry(id))
            XCTAssertEqual(saved.title, "Trip")
            XCTAssertEqual(saved.drawing, editor.drawing)
            let session = try XCTUnwrap(FolioSession(saved.drawing))
            XCTAssertEqual(session.status.count, 2)
            let drawing = try JSONSerialization.jsonObject(with: saved.drawing) as? [String: Any]
            XCTAssertEqual((drawing?["notes"] as? [String: String])?["7"], "თბილისი")

            // Simulate an interrupted write after the upgrade. Recovery must keep both files.
            let partial = Data(original.prefix(12))
            try partial.write(to: file)
            let interrupted = FolioLibrary(workspace: workspace)
            interrupted.load()
            let copyID = try interrupted.recover(id)
            XCTAssertNotEqual(id, copyID)
            let recovered = FolioLibrary(workspace: workspace)
            recovered.load()
            XCTAssertEqual(recovered.entry(copyID)?.drawing, page)
            XCTAssertTrue(recovered.recoveries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), partial)
        }
    }
#endif
