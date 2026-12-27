#if AVEN_FOLIO_FILES
    import AvenCore
    import CAvenFolio
    import XCTest

    @testable import AvenKit
    @testable import AvenUI

    final class FolioRollbackTests: XCTestCase {
        private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        private let source = UUID().uuidString + ".png"

        override func tearDownWithError() throws {
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        }

        private func copyWorkspace(_ workspace: URL, into name: String) throws -> URL {
            let destination = root.appendingPathComponent(name)
            try FileManager.default.copyItem(at: workspace.deletingLastPathComponent(), to: destination)
            return destination.appendingPathComponent(workspace.lastPathComponent)
        }

        private func imagePage() -> Data {
            Data(
                #"""
                {"version":1,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[10,20],"size":[160,100]}],"connectors":[]},
                 "notes":{},"media":{"7":{"kind":"image","source":"\#(source)","name":"Cover","width":160,"height":100,
                 "crop":[0,0,1,1],"turns":0,"flipped":false}}}
                """#.utf8)
        }

        @MainActor
        func testWorkspaceRollbackKeepsMediaTrashAndLaterExport() async throws {
            let workspace = root.appendingPathComponent("original/state.json")
            try FileManager.default.createDirectory(
                at: workspace.deletingLastPathComponent(), withIntermediateDirectories: true)
            let state = try JSONEncoder().encode(Workspace())
            try state.write(to: workspace)
            let original = FolioLibrary(workspace: workspace)
            let note = Data(
                #"""
                {"version":1,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[10,20],"size":[160,100]}],"connectors":[]},
                 "notes":{"7":"Original"}}
                """#.utf8)
            let deleted = try original.create(drawing: note)
            try original.moveToTrash(deleted)
            let (png, _) = try await FolioArchive.export(
                title: "Cover", drawing: note, directory: original.directory, format: .png)
            let id = try await original.importCopy(title: "First", drawing: imagePage(), media: [source: png])
            original.update(id, title: "Before upgrade")
            let before = try XCTUnwrap(original.entry(id))
            XCTAssertNil(before.objectIDs)

            // Upgrade a complete copy. Leave the rollback input untouched.
            let candidate = try copyWorkspace(workspace, into: "candidate")
            let upgraded = FolioLibrary(workspace: candidate)
            upgraded.load()
            try upgraded.persistIDs(id)
            let editor = try XCTUnwrap(FolioSession(before.drawing))
            editor.bindDrawing(to: upgraded, entry: try XCTUnwrap(upgraded.entry(id))) {}
            editor.send(FolioNote)
            XCTAssertNil(editor.failure)
            XCTAssertTrue(upgraded.unsaved.isEmpty)
            let edited = try XCTUnwrap(upgraded.entry(id))
            XCTAssertNotNil(edited.objectIDs)
            XCTAssertNotEqual(edited.drawing, before.drawing)
            let (bytes, missing) = try await FolioArchive.export(
                title: edited.title, drawing: edited.drawing, directory: upgraded.mediaDirectory(id), format: .folio)
            XCTAssertEqual(missing, 0)
            let portable = root.appendingPathComponent("Edited.folio")
            try bytes.write(to: portable)
            let reopened = FolioLibrary(workspace: candidate)
            reopened.load()
            XCTAssertEqual(reopened.entry(id), edited)

            let rollback = try copyWorkspace(workspace, into: "restored")
            XCTAssertEqual(try Data(contentsOf: rollback), state)
            let restored = FolioLibrary(workspace: rollback)
            restored.load()
            XCTAssertEqual(restored.entry(id), before)
            XCTAssertEqual(try Data(contentsOf: restored.mediaDirectory(id).appendingPathComponent(source)), png)
            try restored.restore(deleted)
            XCTAssertEqual(restored.entry(deleted)?.drawing, note)

            // Damage only the disposable restored primary to exercise its own backup and image.
            try Data([0]).write(to: restored.directory.appendingPathComponent(id.uuidString + ".folio"))
            let interrupted = FolioLibrary(workspace: rollback)
            interrupted.load()
            XCTAssertEqual(interrupted.recoveries.first?.entry.title, "First")
            let previous = try interrupted.recover(id)
            XCTAssertEqual(interrupted.entry(previous)?.drawing, before.drawing)
            XCTAssertEqual(
                try Data(contentsOf: interrupted.mediaDirectory(previous).appendingPathComponent(source)), png)

            // Restoring trash and the previous revision must leave the later branch usable.
            let retained = FolioLibrary(workspace: candidate)
            retained.load()
            XCTAssertEqual(retained.trash.map(\.id), [deleted])
            XCTAssertEqual(retained.entry(id), edited)
            let archive = try await FolioArchive.load(portable)
            XCTAssertEqual(archive.missing, 0)
            XCTAssertEqual(Array(archive.media.values), [png])
            let exported = try XCTUnwrap(FolioSession(archive.drawing))
            XCTAssertEqual(exported.status.count, 2)
        }
    }
#endif
