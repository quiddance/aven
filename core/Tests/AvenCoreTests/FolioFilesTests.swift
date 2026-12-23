import Foundation
import XCTest

@testable import AvenCore

final class FolioFilesTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fm = FileManager.default

    override func tearDownWithError() throws {
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
    }

    @MainActor private func store() -> FolioFiles {
        FolioFiles(directory: root, accepts: { _ in true })
    }

    private func page(_ source: String? = nil) -> Data {
        guard let source else { return Data(#"{"version":1}"#.utf8) }
        return Data(#"{"version":1,"media":{"7":{"kind":"image","source":"\#(source)"}}}"#.utf8)
    }

    private func primary(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString + ".folio")
    }

    private func backup(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString + ".recovery")
    }

    @MainActor
    func testDiskFullAtEachWriteBoundaryAndRetry() async throws {
        var fail: String?
        let files = FolioFiles(directory: root, accepts: { _ in true }) { data, url in
            if url.lastPathComponent == fail { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .atomic)
        }
        var entry = FolioFile(drawing: page(), title: "First")
        try files.save(entry)
        entry.title = "Second"
        try files.save(entry)
        let primary = primary(entry.id)
        let previous = backup(entry.id).appendingPathComponent("previous.json")
        let first = try Data(contentsOf: previous)
        let second = try Data(contentsOf: primary)
        entry.title = "Third"
        fail = previous.lastPathComponent
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: previous), first)
        XCTAssertEqual(try Data(contentsOf: primary), second)
        fail = primary.lastPathComponent
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: previous), second)
        XCTAssertEqual(try Data(contentsOf: primary), second)
        XCTAssertEqual(try store().load().entries.first?.title, "Second")
        fail = nil
        try files.save(entry)
        XCTAssertEqual(try store().load().entries, [entry])
        XCTAssertEqual(try Data(contentsOf: previous), second)
    }

    @MainActor
    func testRotationProtectsOnlyReferencedMediaAndDoesNotTouchUndoFiles() async throws {
        let files = store()
        let names = (0..<3).map { _ in UUID().uuidString + ".png" }
        var entry = FolioFile(drawing: page(names[0]))
        let media = files.mediaDirectory(entry.id)
        let recovery = backup(entry.id)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        for name in names { try Data(name.utf8).write(to: media.appendingPathComponent(name)) }
        try files.save(entry)
        entry.drawing = page(names[1])
        try files.save(entry)
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: recovery.path).sorted(), [names[0], "previous.json"].sorted())
        entry.drawing = page()
        try files.save(entry)
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: recovery.path).sorted(), [names[1], "previous.json"].sorted())
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: media.path).sorted(), names.sorted())
        try Data([1]).write(to: recovery.appendingPathComponent(".copying"))
        try Data([2]).write(to: recovery.appendingPathComponent(names[2]))
        try Data([3]).write(to: recovery.appendingPathComponent("keep.txt"))
        try fm.removeItem(at: primary(entry.id))
        try fm.removeItem(at: media)
        let reopened = store()
        let offer = try XCTUnwrap(reopened.load().recoveries.first)
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: recovery.path).sorted(),
            [names[1], "keep.txt", "previous.json"].sorted())
        let copy = try reopened.recover(offer)
        let recovered = reopened.mediaDirectory(copy.id).appendingPathComponent(names[1])
        XCTAssertEqual(try Data(contentsOf: recovered), Data(names[1].utf8))
        XCTAssertFalse(fm.fileExists(atPath: primary(entry.id).path))
        let next = try store().load()
        XCTAssertEqual(next.entries, [copy])
        XCTAssertTrue(next.recoveries.isEmpty)
    }

    @MainActor
    func testOriginalReplacedDuringBackupIsPreserved() async throws {
        let entry = FolioFile(drawing: page())
        let url = primary(entry.id)
        let replacement = Data("replaced".utf8)
        let files = FolioFiles(directory: root, accepts: { _ in true }) { data, target in
            try data.write(to: target, options: .atomic)
            if target.lastPathComponent == "previous.json" { try replacement.write(to: url, options: .atomic) }
        }
        try files.save(entry)
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: url), replacement)
        XCTAssertEqual(try store().load().recoveries.first?.entry, entry)
    }

    @MainActor
    func testExternalReplacementAndInvalidBackupArePreserved() async throws {
        let files = store()
        var entry = FolioFile(drawing: page())
        try files.save(entry)
        entry.title = "New"
        try files.save(entry)
        let partial = Data("{".utf8)
        let previous = backup(entry.id).appendingPathComponent("previous.json")
        try partial.write(to: primary(entry.id))
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: primary(entry.id)), partial)
        let reopened = store()
        let offer = try XCTUnwrap(reopened.load().recoveries.first)
        try partial.write(to: previous)
        XCTAssertThrowsError(try reopened.recover(offer))
        let result = try store().load()
        XCTAssertTrue(result.unreadable)
        XCTAssertTrue(result.entries.isEmpty && result.recoveries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: previous), partial)
    }

    @MainActor
    func testInterruptedRecoveryCleansOnlyStagedFilesBeforeCommit() async throws {
        let files = store()
        let source = UUID().uuidString + ".png"
        let entry = FolioFile(drawing: page())
        try files.save(entry)
        let pending = files.mediaDirectory(UUID())
        let committed = files.mediaDirectory(entry.id)
        for directory in [pending, committed] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            try Data([0]).write(to: directory.appendingPathComponent(source))
            try Data([1]).write(to: directory.appendingPathComponent("keep.txt"))
            try JSONEncoder().encode([source]).write(to: directory.appendingPathComponent(".recovering"))
        }
        XCTAssertEqual(try store().load().entries, [entry])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: pending.path), ["keep.txt"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: committed.path).sorted(), [source, "keep.txt"].sorted())
    }

    @MainActor
    func testMissingMediaCanBeRecoveredAndFailedCopyLeavesNoPublicationOrPartialFolder() async throws {
        let files = store()
        let name = UUID().uuidString + ".png"
        var entry = FolioFile(drawing: page(name))
        let media = files.mediaDirectory(entry.id)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try Data([8, 9]).write(to: media.appendingPathComponent(name))
        try files.save(entry)
        entry.title = "Second"
        try files.save(entry)
        try fm.removeItem(at: media)
        let reopened = FolioFiles(directory: root, accepts: { _ in true }) { data, file in
            if file.pathExtension == "folio" { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: file, options: .atomic)
        }
        let snapshot = try reopened.load()
        XCTAssertEqual(snapshot.entries, [entry])
        let offer = try XCTUnwrap(snapshot.recoveries.first)
        let contents = try fm.contentsOfDirectory(atPath: root.path).sorted()
        XCTAssertThrowsError(try reopened.recover(offer))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).sorted(), contents)
        let next = store()
        let copy = try next.recover(XCTUnwrap(next.load().recoveries.first))
        XCTAssertEqual(try Data(contentsOf: next.mediaDirectory(copy.id).appendingPathComponent(name)), Data([8, 9]))
        XCTAssertEqual(try store().load().entries.count, 2)
    }

    #if os(macOS)
        @MainActor
        func testSymlinkCannotBecomeBackupStorage() async throws {
            let files = store()
            let entry = FolioFile(drawing: page())
            try files.save(entry)
            let other = root.appendingPathComponent("other")
            try fm.createDirectory(at: other, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: backup(entry.id), withDestinationURL: other)
            XCTAssertThrowsError(try files.save(entry))
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: other.path).isEmpty)
            XCTAssertEqual(try store().load().entries, [entry])
        }
    #endif

    @MainActor
    func testInaccessibleDirectoryCanBeRetried() async throws {
        try Data([0]).write(to: root)
        let files = store()
        XCTAssertThrowsError(try files.load())
        let entry = FolioFile(drawing: page())
        XCTAssertThrowsError(try files.save(entry))
        try fm.removeItem(at: root)
        try files.save(entry)
        XCTAssertEqual(try store().load().entries, [entry])
    }
}
