import Foundation
import XCTest

@testable import AvenCore

final class LocalFolioLibraryTests: XCTestCase {
    @MainActor
    func testRetryKeepsTheLatestRevisionAndDoesNotRewriteCleanDocuments() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let workspace = root.appendingPathComponent("Workspace.json")
        let original = Data(#"{"version":1}"#.utf8)
        let latest = Data(#"{"version":2}"#.utf8)
        let library = LocalFolioLibrary(workspace: workspace) { $0 == original || $0 == latest }
        let id = try library.create(drawing: original)
        let clean = try library.create(drawing: original)
        let cleanEntry = library.entry(clean)
        let cleanBackup = library.directory.appendingPathComponent(clean.uuidString + ".recovery")
        let path = library.directory.appendingPathComponent(id.uuidString + ".folio")
        let saved = try Data(contentsOf: path)
        let external = Data("unknown file".utf8)
        try external.write(to: path)
        library.update(id, title: "Draft")
        library.update(id, title: "Final", drawing: latest)
        let pending = library.entry(id)
        XCTAssertFalse(library.retry(id))
        XCTAssertEqual(library.unsaved, [id])
        XCTAssertEqual(try Data(contentsOf: path), external)
        XCTAssertTrue(library.retry(clean))
        XCTAssertFalse(files.fileExists(atPath: cleanBackup.path))
        try saved.write(to: path)
        XCTAssertTrue(library.retry(id))
        XCTAssertTrue(library.unsaved.isEmpty)
        let reopened = LocalFolioLibrary(workspace: workspace) { $0 == original || $0 == latest }
        reopened.load()
        XCTAssertEqual(reopened.entry(id), pending)
        XCTAssertEqual(reopened.entry(clean), cleanEntry)
        XCTAssertFalse(files.fileExists(atPath: workspace.path))
    }
}
