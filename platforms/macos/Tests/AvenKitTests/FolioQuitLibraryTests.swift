import Foundation
import XCTest

@testable import AvenKit

final class FolioQuitLibraryTests: XCTestCase {
    @MainActor
    func testClosedEditorAndSecondWindowShareOneRetry() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let workspace = root.appendingPathComponent("state")
        let store = AvenStore(engine: nil, stateURL: workspace, monitorDownloadFiles: false)
        defer { store.shutdown() }
        let library = try XCTUnwrap(store.folios)
        let child = store.makeRegularWindowStore()
        XCTAssertTrue(child.folios === library)
        let first = try library.create(drawing: testFolioPage("1"))
        let second = try library.create(drawing: testFolioPage("2"))
        let clean = try library.create(drawing: testFolioPage("3"))
        let original = library.entry(clean)
        let backup = root.appendingPathComponent("backup")
        try files.moveItem(at: library.directory, to: backup)
        try Data([0]).write(to: library.directory)
        child.folios?.update(first, title: "First", drawing: testFolioPage("4"))
        library.update(second, title: "Second")
        child.shutdown()
        XCTAssertNil(store.librarySection)
        XCTAssertNil(store.selectedFolioID)
        XCTAssertEqual(library.unsaved, [first, second])
        let latest = library.entry(first)
        var results = [Bool]()
        library.confirmQuit { count, respond in
            XCTAssertEqual(count, 2)
            respond(.cancel)
        } checkPages: { _ in
            XCTFail("Quit was cancelled")
        } completion: {
            results.append($0)
        }
        XCTAssertEqual(results, [false])
        XCTAssertEqual(library.entry(first), latest)
        XCTAssertEqual(library.unsaved, [first, second])

        var prompted = false
        library.confirmQuit { count, respond in
            XCTAssertEqual(count, 2)
            guard !prompted else { XCTFail("Retry failed"); respond(.cancel); return }
            prompted = true
            do {
                try files.removeItem(at: library.directory)
                try files.moveItem(at: backup, to: library.directory)
            } catch {
                XCTFail(error.localizedDescription)
                respond(.cancel)
                return
            }
            respond(.retry)
        } checkPages: { respond in
            respond(true)
        } completion: {
            results.append($0)
        }
        XCTAssertTrue(prompted)
        XCTAssertEqual(results, [false, true])
        XCTAssertTrue(library.unsaved.isEmpty)
        let reopened = FolioLibrary(workspace: workspace)
        reopened.load()
        XCTAssertEqual(reopened.entry(first), latest)
        XCTAssertEqual(reopened.entry(second)?.title, "Second")
        XCTAssertEqual(reopened.entry(clean), original)
    }
}
