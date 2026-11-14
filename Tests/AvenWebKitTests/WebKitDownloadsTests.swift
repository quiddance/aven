import AvenCore
@testable import AvenWebKit
import XCTest

@MainActor
final class WebKitDownloadsTests: XCTestCase {
    func testCatalogRestoresSearchFiltersAndRejectsReplacedFiles() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = UUID()
        var first = record(profile: profile, name: "Sunset.jpg", mime: "image/jpeg", state: .complete)
        let second = record(profile: UUID(), name: "Trail Notes.txt", mime: "text/plain", state: .running)
        let original = directory.appending(path: first.path)
        try FileManager.default.createDirectory(
            at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("original".utf8).write(to: original)
        first.fileIdentity = try XCTUnwrap(WebKitDownloads.identity(original))
        try JSONEncoder().encode([first, second]).write(to: directory.appending(path: "index.json"))

        let downloads = WebKitDownloads(isPrivate: false, directory: directory)
        XCTAssertEqual(downloads.items.map(\.state), [.complete, .interrupted])
        XCTAssertEqual(downloads.verifiedURL(for: first)?.path, original.path)
        XCTAssertEqual(downloads.items.first?.source, "https://example.com/files")

        var filter = DownloadFilter()
        filter.query = "sUnset"
        filter.profile = profile
        filter.state = .complete
        filter.mediaOnly = true
        filter.kind = .image
        XCTAssertEqual(downloads.matching(filter).map(\.id), [first.id])
        filter.kind = .audio
        XCTAssertTrue(downloads.matching(filter).isEmpty)

        try FileManager.default.moveItem(at: original, to: original.appendingPathExtension("original"))
        try Data("replacement".utf8).write(to: original)
        XCTAssertNil(downloads.verifiedURL(for: first))

        downloads.removeFromList(first.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(WebKitDownloads(isPrivate: false, directory: directory).items.map(\.id), [second.id])
    }

    func testRelaunchRecoversOnlyVerifiedCompletedTransfers() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let staging = directory.appending(path: "In Progress")
        let bytes = Data("download".utf8)
        let files = FileManager.default

        var moved = record(profile: UUID(), name: "moved.txt", mime: "text/plain", state: .running)
        var pending = record(profile: UUID(), name: "pending.txt", mime: "text/plain", state: .running)
        var collision = record(profile: UUID(), name: "collision.txt", mime: "text/plain", state: .running)
        var changed = record(profile: UUID(), name: "changed.txt", mime: "text/plain", state: .running)
        let unmarked = record(profile: UUID(), name: "unmarked.txt", mime: "text/plain", state: .running)
        var paused = record(profile: UUID(), name: "paused.txt", mime: "text/plain", state: .running)
        paused.paused = true

        func write(_ item: inout DownloadRecord, to root: URL) throws -> URL {
            let file = root.appending(path: item.path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
            item.fileIdentity = try XCTUnwrap(WebKitDownloads.identity(file))
            item.received = Int64(bytes.count)
            item.total = item.received
            return file
        }

        let movedFile = try write(&moved, to: directory)
        let pendingFile = try write(&pending, to: staging)
        let collisionStage = try write(&collision, to: staging)
        let collisionFile = directory.appending(path: collision.path)
        try files.createDirectory(at: collisionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("my files".utf8).write(to: collisionFile)
        let changedFile = try write(&changed, to: directory)
        try Data("shorter".utf8).write(to: changedFile)
        XCTAssertEqual(WebKitDownloads.identity(changedFile), changed.fileIdentity)
        var fixture = unmarked
        let unmarkedFile = try write(&fixture, to: directory)
        fixture = paused
        let pausedFile = try write(&fixture, to: staging)
        let neighbor = pausedFile.appendingPathExtension("other")
        try bytes.write(to: neighbor)

        let index = directory.appending(path: "index.json")
        try JSONEncoder().encode([moved, pending, collision, changed, unmarked, paused]).write(to: index)
        let downloads = WebKitDownloads(isPrivate: false, directory: directory)
        XCTAssertEqual(
            downloads.items.map(\.state),
            [
                .complete, .complete, .interrupted, .interrupted, .interrupted, .interrupted,
            ])
        XCTAssertEqual(downloads.verifiedURL(for: moved)?.path, movedFile.path)
        XCTAssertEqual(downloads.verifiedURL(for: pending)?.path, directory.appending(path: pending.path).path)
        XCTAssertFalse(files.fileExists(atPath: pendingFile.path))
        XCTAssertEqual(try Data(contentsOf: collisionFile), Data("my files".utf8))
        XCTAssertEqual(try Data(contentsOf: collisionStage), bytes)
        XCTAssertEqual(try Data(contentsOf: changedFile), Data("shorter".utf8))
        XCTAssertEqual(try Data(contentsOf: unmarkedFile), bytes)
        XCTAssertFalse(files.fileExists(atPath: pausedFile.path))
        XCTAssertTrue(files.fileExists(atPath: neighbor.path))
        XCTAssertEqual(try JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: index)), downloads.items)
    }

    func testCatalogDoesNotFollowLinksOrAllowUnsafeDestinations() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let outside = directory.appending(path: "elsewhere.txt")
        try Data("outside".utf8).write(to: outside)
        var candidate = record(profile: UUID(), name: "download.txt", mime: "text/plain", state: .complete)
        let link = directory.appending(path: candidate.path)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        candidate.fileIdentity = WebKitDownloads.identity(outside)
        let index = directory.appending(path: "index.json")
        try JSONEncoder().encode([candidate]).write(to: index)

        let downloads = WebKitDownloads(isPrivate: false, directory: directory)
        XCTAssertNil(downloads.verifiedURL(for: candidate))
        XCTAssertEqual(WebKitDownloads.filename("../../report.pdf"), "report.pdf")
        XCTAssertEqual(WebKitDownloads.filename(".."), "Download")
        XCTAssertEqual(WebKitDownloads.filename("C:\\Users\\Aven\\report.pdf"), "report.pdf")
        XCTAssertNil(WebKitDownloads.shareableSource(try XCTUnwrap(URL(string: "blob:https://example.com/resource"))))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testPrivateStoreNeverLoadsCatalogAndDiscardsItsDirectory() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = record(profile: UUID(), name: "Private.txt", mime: "text/plain", state: .complete)
        try JSONEncoder().encode([saved]).write(to: directory.appending(path: "index.json"))
        let downloads = WebKitDownloads(isPrivate: true, directory: directory)
        XCTAssertTrue(downloads.items.isEmpty)
        downloads.discardPrivateDownloads()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testUnreadableCatalogIsPreserved() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = directory.appending(path: "index.json")
        let original = Data("unreadable".utf8)
        try original.write(to: index)
        let downloads = WebKitDownloads(isPrivate: false, directory: directory)
        XCTAssertNotNil(downloads.catalogError)
        downloads.removeFromList(UUID().uuidString)
        XCTAssertEqual(try Data(contentsOf: index), original)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func record(profile: UUID, name: String, mime: String, state: DownloadState) -> DownloadRecord {
        let id = UUID().uuidString
        return DownloadRecord(
            id: id, profile: profile, name: name, path: "\(id)/\(name)",
            source: "https://user:secret@example.com/files", mime: mime, state: state, started: Date())
    }
}
