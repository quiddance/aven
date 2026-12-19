import XCTest
@testable import AvenKit

final class DownloadIndexTests: XCTestCase {
    @MainActor func testSavedCapturePersistsInMediaOnly() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("index.sqlite")
        let profile = UUID()
        let store = DownloadStore(databaseURL: database)
        let bytes = Data([137, 80, 78, 71])
        try await store.saveScreenshot(
            bytes, profile: profile, host: "localhost", directory: directory.appendingPathComponent("Screenshots"))

        let index = try DownloadIndex(url: database)
        let downloads = try await index.search(DownloadFilter())
        let recent = try await index.recent()
        XCTAssertTrue(downloads.isEmpty)
        XCTAssertTrue(recent.isEmpty)
        var filter = DownloadFilter()
        filter.mediaOnly = true
        filter.profile = profile
        let media = try await index.search(filter)
        let capture = try XCTUnwrap(media.first)
        XCTAssertTrue(capture.isScreenshot)
        XCTAssertEqual(capture.host, "localhost")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(capture.previewURL)), bytes)
    }

    func testPreviewRejectsAnIndexedPathAfterTheFileIsReplaced() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("download.txt")
        try Data("original".utf8).write(to: file)
        let record = DownloadRecord(
            id: UUID().uuidString, profile: UUID(), name: file.lastPathComponent, path: file.path,
            source: "https://example.test/", mime: "text/plain", state: .complete, started: Date())
        let index = try DownloadIndex(url: directory.appendingPathComponent("index.sqlite"))
        try await index.upsert([record])
        let result = try await index.record(record.id)
        let indexed = try XCTUnwrap(result)
        XCTAssertEqual(indexed.previewURL, file)
        try FileManager.default.moveItem(at: file, to: directory.appendingPathComponent("original.txt"))
        try Data("replacement".utf8).write(to: file)
        XCTAssertNil(indexed.previewURL)
    }

    @MainActor
    func testPreviewSelectionFollowsRenamesDeletionAndFilterChanges() async throws {
        let files = FileManager.default
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        // As in AvenStore, keep SQLite and its sidecars outside the watched download directory.
        let downloads = directory.appendingPathComponent("Downloads", isDirectory: true)
        try files.createDirectory(at: downloads, withIntermediateDirectories: true)
        let source = downloads.appendingPathComponent("preview.txt")
        let renamed = downloads.appendingPathComponent("renamed.txt")
        try Data("Preview fixture".utf8).write(to: source)
        let identity = try XCTUnwrap(DownloadIndex.identity(source))
        let store = DownloadStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        var record = DownloadRecord(
            id: UUID().uuidString, profile: UUID(), name: "preview.txt", path: source.path,
            source: "https://example.com/preview.txt", mime: "text/plain", state: .complete, started: Date())

        func waitFor(_ stage: String, _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(30)
            while !condition(), store.failure == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertNil(store.failure, stage)
            XCTAssertTrue(
                condition(),
                "\(stage) timed out, selected \(store.selection?.name ?? "none"), rows \(store.items.count)")
        }

        store.receive(record)
        try await waitFor("Initial indexing") { store.items.count == 1 }
        store.select(store.items.first)
        XCTAssertEqual(store.selection?.previewURL, source)
        record.blocked = true
        XCTAssertNil(record.previewURL)
        record.blocked = false
        record.state = .running
        XCTAssertNil(record.previewURL)

        try files.moveItem(at: source, to: renamed)
        XCTAssertEqual(DownloadIndex.identity(renamed), identity)
        store.reconcileFiles()
        try await waitFor("Rename") { store.selection?.path == renamed.path }
        XCTAssertEqual(store.selection?.id, record.id)
        XCTAssertEqual(store.selection?.name, "renamed.txt")
        XCTAssertEqual(store.selection?.previewURL, renamed)
        store.filter.query = "renamed"
        XCTAssertNil(store.selection)
        try await waitFor("Filtered search") { store.items.first?.path == renamed.path }
        let result = try XCTUnwrap(store.items.first)
        XCTAssertEqual(result.id, record.id)
        store.select(result)
        XCTAssertEqual(store.selection?.previewURL, renamed)
        try files.removeItem(at: renamed)
        store.reconcileFiles()
        try await waitFor("Deletion") { store.selection == nil && store.items.isEmpty }
    }

    func testIndexedSearchFiltersAndKeysetPagination() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = try DownloadIndex(url: directory.appendingPathComponent("index.sqlite"))
        let profile = UUID(), other = UUID(), date = Date()
        let records = (0..<181).map { number in DownloadRecord(id: UUID().uuidString, profile: number % 2 == 0 ? profile : other,
            name: "Résumé Report \(number).pdf", path: directory.appendingPathComponent("Report \(number).pdf").path,
            source: "https://files.example.com/report", mime: "application/pdf", state: .running, started: date) }
        try await index.upsert(records)
        let first = try await index.search(DownloadFilter())
        let second = try await index.search(DownloadFilter(), before: first.last)
        let third = try await index.search(DownloadFilter(), before: second.last)
        XCTAssertEqual(first.count, 80); XCTAssertEqual(second.count, 80); XCTAssertEqual(third.count, 21)
        XCTAssertEqual(Set((first + second + third).map(\.id)).count, 181)
        var filter = DownloadFilter(); filter.query = "resume rep"; filter.profile = profile; filter.kind = .document
        let filtered = try await index.search(filter, limit: 500)
        XCTAssertEqual(filtered.count, 91)
        filter.query = "\" OR *"
        let escaped = try await index.search(filter); XCTAssertTrue(escaped.isEmpty)
        filter.query = "example"; filter.state = .complete
        let noneCompleted = try await index.search(filter); XCTAssertTrue(noneCompleted.isEmpty)
        try await index.remove(first[0].id)
        let remaining = try await index.search(DownloadFilter(), limit: 500); XCTAssertEqual(remaining.count, 180)
        let recent = try await index.recent()
        XCTAssertEqual(recent.count, 5)
        let newest = try await index.search(DownloadFilter(), limit: 5)
        XCTAssertEqual(recent.map(\.id), Array(newest.reversed().map(\.id)))
    }

    func testFileRenameMoveDeleteAndOldEngineSnapshotKeepIdentity() async throws {
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("Downloads/old.txt")
        let moved = directory.appendingPathComponent("Moved/renamed.txt")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("test".utf8).write(to: source)
        let database = directory.appendingPathComponent("index.sqlite")
        let index = try DownloadIndex(url: database)
        let record = DownloadRecord(id: UUID().uuidString, profile: UUID(), name: "old.txt", path: source.path, source: "https://example.com/old.txt", mime: "text/plain", state: .complete, started: Date())
        try await index.upsert([record])
        try FileManager.default.moveItem(at: source, to: moved)
        try await index.reconcile()
        var rows = try await index.search(DownloadFilter())
        XCTAssertEqual(rows.first?.name, "renamed.txt"); XCTAssertEqual(rows.first?.path, moved.path)
        try await index.upsert([record])
        rows = try await index.search(DownloadFilter())
        XCTAssertEqual(rows.first?.path, moved.path)
        var filter = DownloadFilter(); filter.query = "renamed"
        rows = try await index.search(filter); XCTAssertEqual(rows.count, 1)
        let reopened = try DownloadIndex(url: database)
        try await reopened.reconcile()
        let persisted = try await reopened.search(filter); XCTAssertEqual(persisted.first?.path, moved.path)
        try FileManager.default.removeItem(at: moved)
        try Data("replacement".utf8).write(to: moved)
        try await index.reconcile()
        let replaced = try await index.search(DownloadFilter()); XCTAssertTrue(replaced.isEmpty)
    }

    @MainActor func testAggregateProgressAndSnapshotBoundary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        var a = DownloadRecord(id: "a", profile: UUID(), name: "a", path: "", source: "https://example.com", mime: "text/plain", state: .running, started: Date())
        a.total = 100; a.received = 50
        var b = a; b.id = "b"; b.total = 300; b.received = 75
        store.receive(a); store.receive(b)
        XCTAssertEqual(store.overallProgress!, 0.3125, accuracy: 0.0001)
        b.total = 0; store.receive(b); XCTAssertNil(store.overallProgress)
        a.state = .cancelled; b.state = .complete; store.receive(a); store.receive(b)
        XCTAssertTrue(store.active.isEmpty)
        XCTAssertNil(DownloadRecord(snapshot: ["id": "invalid", "profile": "invalid"]))
        // Let queued database work finish before removing its test-only directory.
        try await Task.sleep(for: .milliseconds(500))
    }
}
