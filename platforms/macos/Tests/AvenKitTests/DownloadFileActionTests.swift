import AppKit
import XCTest

@testable import AvenKit

final class DownloadFileActionTests: XCTestCase {
    @MainActor
    func testOpenForwardsOnlyTheCompletedIdentityVerifiedFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = DownloadOpeningEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let item = try await download(in: directory, store: store)
        store.downloads.select(item)
        store.downloadAction("open", item: item)
        XCTAssertEqual(engine.actions.count, 1)
        XCTAssertEqual(engine.actions.first?.action, "open")
        XCTAssertEqual(engine.actions.first?.id, item.id)
        XCTAssertEqual(engine.actions.first?.path, item.path)
        XCTAssertEqual(store.downloads.selection?.id, item.id)
        engine.actions.removeAll()
        var blocked = item
        blocked.blocked = true
        var running = item
        running.state = .running
        for invalid in [blocked, running] {
            store.downloadAction("open", item: invalid)
            XCTAssertTrue(engine.actions.isEmpty)
        }
        try FileManager.default.moveItem(
            atPath: item.path, toPath: directory.appendingPathComponent("original.txt").path)
        store.downloadAction("open", item: item)
        XCTAssertTrue(engine.actions.isEmpty, "A missing file must not reach the engine open operation")
        try Data("replacement".utf8).write(to: URL(fileURLWithPath: item.path))
        store.downloadAction("open", item: item)
        XCTAssertTrue(engine.actions.isEmpty, "A replaced file must not reach the engine open operation")
    }

    @MainActor
    func testCopyPlacesTheFileOnThePasteboardAndHideKeepsIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), pasteboard: pasteboard)
        defer { store.shutdown() }
        let item = try await download(in: directory, store: store)
        store.downloads.select(item)
        store.downloadAction("copy", item: item)
        let copied = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        XCTAssertEqual(copied, [URL(fileURLWithPath: item.path)])
        store.downloadAction("remove", item: item)
        let removed = await waitFor { store.downloads.items.isEmpty }
        XCTAssertTrue(removed)
        XCTAssertNil(store.downloads.selection)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
        XCTAssertNil(store.error)
    }

    @MainActor
    func testCopyAndTrashRejectBlockedIncompleteAndReplacedFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), pasteboard: pasteboard)
        defer { store.shutdown() }
        let item = try await download(in: directory, store: store)
        pasteboard.setString("Keep the clipboard", forType: .string)
        var blocked = item
        blocked.blocked = true
        var incomplete = item
        incomplete.state = .running
        for invalid in [blocked, incomplete] {
            store.downloadAction("copy", item: invalid)
            store.downloadAction("trash", item: invalid)
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
            XCTAssertEqual(pasteboard.string(forType: .string), "Keep the clipboard")
        }
        try FileManager.default.moveItem(
            atPath: item.path, toPath: directory.appendingPathComponent("original.txt").path)
        try Data("replacement".utf8).write(to: URL(fileURLWithPath: item.path))
        store.downloadAction("copy", item: item)
        store.downloadAction("trash", item: item)
        XCTAssertEqual(try String(contentsOfFile: item.path, encoding: .utf8), "replacement")
        XCTAssertEqual(pasteboard.string(forType: .string), "Keep the clipboard")
    }

    @MainActor
    func testHideDoesNotCancelAnActiveDownloadThroughAnOldCompletedRow() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let item = try await download(in: directory, store: store)
        var running = item
        running.state = .running
        store.downloads.receive(running)
        store.downloadAction("remove", item: item)
        let updated = await waitFor { store.downloads.items.first?.state == .running }
        XCTAssertTrue(updated)
        XCTAssertEqual(store.downloads.active.map(\.id), [item.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
    }

    @MainActor
    func testTrashMovesTheFileAndRemovesItsRecord() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let item = try await download(in: directory, store: store)
        let source = URL(fileURLWithPath: item.path)
        let identity = DownloadIndex.identity(source)
        let trash = try files.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: source, create: false)
            .appendingPathComponent(source.lastPathComponent)
        XCTAssertFalse(files.fileExists(atPath: trash.path))
        defer {
            if identity != nil, DownloadIndex.identity(trash) == identity,
                (try? Data(contentsOf: trash)) == Data("owned download fixture".utf8)
            {
                try? files.removeItem(at: trash)
            }
        }
        store.downloadAction("trash", item: item)
        XCTAssertNil(store.error)
        XCTAssertFalse(files.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: trash), Data("owned download fixture".utf8))
        let removed = await waitFor { store.downloads.items.isEmpty }
        XCTAssertTrue(removed)
    }

    @MainActor
    private func download(in directory: URL, store: AvenStore) async throws -> DownloadRecord {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Bookmark reconciliation can resolve the temporary directory's /var symlink.
        let file = directory.resolvingSymlinksInPath().appendingPathComponent(
            "aven-download-fixture-\(UUID().uuidString).txt")
        try Data("owned download fixture".utf8).write(to: file)
        let identity = try XCTUnwrap(DownloadIndex.identity(file))
        let id = UUID().uuidString
        store.downloads.receive(
            DownloadRecord(
                id: id, profile: store.selectedProfileID, name: file.lastPathComponent, path: file.path,
                source: "https://example.test/file", mime: "text/plain", state: .complete, started: Date()))
        let indexed = await waitFor {
            store.downloads.items.first?.id == id || store.downloads.failure != nil
        }
        XCTAssertTrue(indexed, "Timed out waiting for the verified download to appear")
        XCTAssertNil(store.downloads.failure)
        let item = try XCTUnwrap(store.downloads.items.first)
        let preview = try XCTUnwrap(item.previewURL)
        XCTAssertEqual(preview.resolvingSymlinksInPath(), file)
        XCTAssertEqual(DownloadIndex.identity(preview), identity)
        return item
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while !Task.isCancelled, ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}

@MainActor
private final class DownloadOpeningEngine: TestEngine {
    var actions: [(action: String, id: String, path: String)] = []

    override func performDownloadAction(_ action: String, identifier: String, resolvedPath: String) {
        actions.append((action, identifier, resolvedPath))
    }
}
