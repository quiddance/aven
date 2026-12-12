import XCTest
import CSQLite

@testable import AvenKit

final class DownloadCatalogTests: XCTestCase {
    @MainActor
    func testRemountRebindsOnlyTheSameInodeInsideTheProfile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Profile"), database = root.appendingPathComponent("index.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let paths = [
            directory.appendingPathComponent("same.txt"), directory.appendingPathComponent("replaced.txt"),
            root.appendingPathComponent("external.txt"),
        ]
        let profile = UUID()
        var records = [DownloadRecord]()
        for path in paths {
            try Data("fixture".utf8).write(to: path)
            records.append(
                DownloadRecord(
                    id: UUID().uuidString, profile: profile, name: path.lastPathComponent,
                    path: path.path, source: "", mime: "text/plain", state: .complete, started: Date()))
        }
        let original = try DownloadIndex(url: database)
        try await original.upsert(records)
        await original.close()
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK)
        let sql = "UPDATE downloads SET identity='0:' || substr(identity,instr(identity,':')+1)"
        XCTAssertEqual(sqlite3_exec(connection, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(connection)
        try Data("replacement".utf8).write(to: paths[1], options: .atomic)
        let index = try DownloadIndex(url: database)
        try await index.remountFiles(profile, directory: directory)
        let rebound = try await index.records(profile: profile)
        XCTAssertNotNil(rebound.first(where: { $0.id == records[0].id })?.previewURL)
        XCTAssertNil(rebound.first(where: { $0.id == records[1].id })?.previewURL)
        XCTAssertNil(rebound.first(where: { $0.id == records[2].id })?.previewURL)
        await index.close()
    }

    func testPrivateRowsMoveOutOfOrdinaryFilesAndCannotBeWrittenWhileClosed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ordinary = root.appendingPathComponent("ordinary.sqlite"),
            vault = root.appendingPathComponent("vault/index.sqlite")
        let profile = UUID(), marker = "private-download-fixture-9d7b"
        let record = DownloadRecord(
            id: marker, profile: profile, name: marker + ".txt", path: "/fixture/" + marker,
            source: "https://" + marker + ".test/", mime: "text/plain", state: .running, started: Date())
        let catalog = try DownloadCatalog(url: ordinary)
        try await catalog.upsert([record])
        await catalog.protect([profile])
        let hidden = try await catalog.search(DownloadFilter())
        XCTAssertTrue(hidden.isEmpty)
        try await catalog.open(profile, at: vault)
        let open = try await catalog.search(DownloadFilter())
        XCTAssertEqual(open.map(\.id), [record.id])
        for suffix in ["", "-wal", "-shm"] {
            let path = URL(fileURLWithPath: ordinary.path + suffix)
            if FileManager.default.fileExists(atPath: path.path) {
                XCTAssertNil(try Data(contentsOf: path).range(of: Data(marker.utf8)))
            }
        }
        await catalog.close(profile)
        try await catalog.upsert([record])
        let closed = try await catalog.search(DownloadFilter())
        XCTAssertTrue(closed.isEmpty)
        try await catalog.open(profile, at: vault)
        let reopened = try await catalog.record(record.id)
        XCTAssertEqual(reopened?.id, record.id)
        try await catalog.release(profile, at: vault)
        let ordinaryAgain = try await catalog.search(DownloadFilter())
        XCTAssertEqual(ordinaryAgain.map(\.id), [record.id])
    }
}
