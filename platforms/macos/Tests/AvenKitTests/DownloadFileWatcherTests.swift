import XCTest
@testable import AvenKit

final class DownloadFileWatcherTests: XCTestCase {
    @MainActor
    func testRemovingOneRecordWhileAnotherIsQueuedStillTracksExternalMoves() async throws {
        let files = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let profile = UUID()
        func fixture(_ name: String) throws -> DownloadRecord {
            let directory = root.appendingPathComponent(name)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("old.txt")
            try Data(name.utf8).write(to: file)
            return DownloadRecord(
                id: UUID().uuidString, profile: profile, name: "old.txt", path: file.path,
                source: "https://example.test/old.txt", mime: "text/plain", state: .complete, started: Date())
        }
        let first = try fixture("one")
        let second = try fixture("two")
        let store = DownloadStore(databaseURL: root.appendingPathComponent("index.sqlite"))
        func waitUntil(line: UInt = #line, _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while !condition(), store.failure == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertNil(store.failure)
            XCTAssertTrue(condition(), "Indexed files \(store.items.map(\.name))", line: line)
        }
        store.receive(first)
        try await waitUntil { store.items.first?.id == first.id }
        store.receive(second)
        store.remove(first.id)
        try await waitUntil { store.items.map(\.id) == [second.id] }
        // Allow the initial registration and startup reconciliation to finish.
        try await Task.sleep(for: .milliseconds(750))
        let moved = root.appendingPathComponent("two/new.txt")
        try files.moveItem(at: URL(fileURLWithPath: second.path), to: moved)
        try await waitUntil { store.items.first?.path == moved.path }
    }

    @MainActor
    func testRegistrationReconcilesAndReportsRenamesUntilStopped() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let old = directory.appendingPathComponent("old")
        try Data().write(to: old)
        var callbacks = 0
        let watcher = DownloadFileWatcher { callbacks += 1 }
        watcher.watch([])
        watcher.watch([directory.path])
        watcher.watch([])
        await watcher.finishPendingChanges()
        await Task.yield()
        XCTAssertEqual(callbacks, 0)

        watcher.watch([directory.path])
        await watcher.finishPendingChanges()
        for _ in 0..<100 where callbacks == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThan(callbacks, 0)
        let registered = callbacks
        try files.moveItem(at: old, to: directory.appendingPathComponent("renamed"))
        for _ in 0..<100 where callbacks == registered { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertGreaterThan(callbacks, registered)
        watcher.watch([])
        await watcher.finishPendingChanges()
    }
}
