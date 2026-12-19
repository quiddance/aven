import CSQLite
import XCTest

@testable import AvenKit

@MainActor
final class DownloadRenameTests: XCTestCase {
    func testRenameWithMissingBookmarkKeepsOriginalAndRejectsReplacement() async throws {
        let files = FileManager.default
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let database = directory.appendingPathComponent("index.sqlite")
        let original = directory.appendingPathComponent("download.txt")
        let renamed = directory.appendingPathComponent("renamed.txt")
        try Data("original".utf8).write(to: original)
        let index = try DownloadIndex(url: database)
        let record = DownloadRecord(
            id: UUID().uuidString, profile: UUID(), name: original.lastPathComponent, path: original.path,
            source: "https://example.test/", mime: "text/plain", state: .complete, started: Date())
        try await index.upsert([record])

        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK)
        defer { sqlite3_close(connection) }
        XCTAssertEqual(sqlite3_exec(connection, "UPDATE downloads SET bookmark=NULL", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_changes(connection), 1)

        try files.moveItem(at: original, to: renamed)
        try Data("replacement".utf8).write(to: original)
        try await index.reconcile()
        let updated = try await index.record(record.id)
        XCTAssertEqual(updated?.previewURL, renamed)
        XCTAssertEqual(updated?.name, renamed.lastPathComponent)

        try files.removeItem(at: renamed)
        try await index.reconcile()
        let deleted = try await index.record(record.id)
        XCTAssertNil(deleted)
        await index.close()
    }
}
