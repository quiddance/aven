import AvenCore
import AvenDownloadRepository
import Foundation
import XCTest

final class DownloadRepositoryTests: XCTestCase {
    func testCanonicalIDsProfileScopeAndFailedBatch() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("téléchargements.sqlite")
        let profile = UUID()
        let work = UUID()
        let guid = UUID()
        let repository = try DownloadRepository(url: url)
        let personal = entry(guid, profile: profile, name: "Café.txt")
        let another = entry(guid, profile: work, name: "Work.txt")
        try repository.upsert([personal], in: profile)
        try repository.upsert([another], in: work)
        var canonical = personal.record
        canonical.id = "\(profile.uuidString.lowercased()):\(guid.uuidString.lowercased())"
        try repository.upsert([.init(canonical, kind: .document)], in: profile)
        do {
            let uncommitted = entry(UUID(), profile: profile, name: "Rollback.txt")
            try repository.upsert([uncommitted, another], in: profile)
            XCTFail("Wrong actual profile must roll back the complete batch")
        } catch let error as DownloadRepository.Failure {
            XCTAssertEqual(error, .invalidRecord)
        }
        canonical.id = "\(work.uuidString):\(guid.uuidString)"
        do {
            try repository.upsert([.init(canonical, kind: .document)], in: profile)
            XCTFail("The embedded profile must agree with the validated engine context")
        } catch let error as DownloadRepository.Failure {
            XCTAssertEqual(error, .invalidRecord)
        }
        var collision = personal.record
        collision.started = Date(timeIntervalSince1970: 2)
        do {
            try repository.upsert([.init(collision, kind: .document)], in: profile)
            XCTFail("A different transfer cannot replace the same profile and GUID")
        } catch let error as DownloadRepository.Failure {
            XCTAssertEqual(error, .invalidRecord)
        }
        let reopened = try DownloadRepository(url: url)
        let rows = try reopened.search(DownloadFilter())
        XCTAssertEqual(rows.count, 2)
        let scoped = try reopened.record(guid: guid, in: work)
        XCTAssertEqual(scoped?.id, "\(work.uuidString):\(guid.uuidString)")
        XCTAssertEqual(scoped?.name, "Work.txt")
        try reopened.remove(guid: guid, in: work)
        let remaining = try reopened.search(DownloadFilter())
        XCTAssertEqual(remaining.map(\.name), ["Café.txt"])
    }

    func testStablePaginationAndReferenceFTSSearch() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try DownloadRepository(url: directory.appendingPathComponent("downloads.sqlite"))
        let profile = UUID()
        let label = "Résumé Report"
        let entries = (0..<161).map { entry(UUID(), profile: profile, name: "\(label) \($0).txt") }
        try repository.upsert(entries, in: profile)
        var filter = DownloadFilter()
        filter.profile = profile
        filter.kind = .document
        filter.query = "resume rep"
        let first = try repository.search(filter, limit: 999)
        let second = try repository.search(filter, before: first.last)
        let third = try repository.search(filter, before: second.last)
        let ids = (first + second + third).map(\.id)
        XCTAssertEqual([first.count, second.count, third.count], [80, 80, 1])
        XCTAssertEqual(ids, ids.sorted(by: >))
        XCTAssertEqual(Set(ids).count, 161)
        filter.query = "\" OR *"
        let escaped = try repository.search(filter)
        XCTAssertTrue(escaped.isEmpty)
        filter.query = "résumé files"
        filter.state = .complete
        let inactive = try repository.search(filter)
        XCTAssertTrue(inactive.isEmpty)
        filter.state = .running
        let active = try repository.search(filter, limit: 2)
        XCTAssertEqual(active.count, 2)
    }

    func testIdentityPreservingRenameAndUnavailableReplacement() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("downloads.sqlite")
        let repository = try DownloadRepository(url: url)
        let profile = UUID()
        let guid = UUID()
        let original = enginePath("old.txt", in: directory)
        let changed = enginePath("renamed.txt", in: directory)
        let running = entry(guid, profile: profile, name: "old.txt", path: original)
        try repository.upsert([running], in: profile)
        var completed = running.record
        completed.state = .complete
        let verified = DownloadRepository.Entry(completed, kind: .document, currentIdentity: "original-file")
        try repository.upsert([verified], in: profile)
        try repository.reconcileFile(
            guid: guid, in: profile, at: original, name: "old.txt", kind: .document, identity: nil)
        try repository.upsert([verified], in: profile)
        let missing = try repository.record(guid: guid, in: profile)
        XCTAssertNil(missing)
        try repository.reconcileFile(
            guid: guid, in: profile, at: changed, name: "renamed.txt", kind: .document,
            identity: "original-file")
        try repository.upsert([verified, running], in: profile)
        let moved = try repository.record(guid: guid, in: profile)
        XCTAssertEqual(moved?.name, "renamed.txt")
        XCTAssertEqual(moved?.path, changed)
        XCTAssertEqual(moved?.fileIdentity, "original-file")
        XCTAssertEqual(moved?.state, .complete)
        try repository.reconcileFile(
            guid: guid, in: profile, at: changed, name: "renamed.txt", kind: .document,
            identity: "replacement")
        try repository.upsert([verified], in: profile)
        let reopened = try DownloadRepository(url: url)
        let replaced = try reopened.record(guid: guid, in: profile)
        XCTAssertNil(replaced)
        try reopened.reconcileFile(
            guid: guid, in: profile, at: changed, name: "renamed.txt", kind: .document, identity: "original-file")
        let reconciled = try reopened.record(guid: guid, in: profile)
        XCTAssertEqual(reconciled?.fileIdentity, "original-file")
        var blocked = completed
        blocked.blocked = true
        try reopened.upsert([.init(blocked, kind: .document), verified], in: profile)
        let safetyState = try reopened.record(guid: guid, in: profile)
        XCTAssertEqual(safetyState?.blocked, true)
        XCTAssertNil(safetyState?.previewPath(acceptsPath: { _ in true }))
    }

    private func entry(_ guid: UUID, profile: UUID, name: String, path: String = "") -> DownloadRepository.Entry {
        DownloadRepository.Entry(
            DownloadRecord(
                id: guid.uuidString, profile: profile, name: name, path: path, source: "https://files.example.test/",
                mime: "text/plain", state: .running, started: Date(timeIntervalSince1970: 1)),
            kind: .document)
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "café-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func enginePath(_ name: String, in directory: URL) -> String {
        let url = directory.appendingPathComponent(name)
        let path = url.path(percentEncoded: false)
        #if os(Windows)
            return path.hasPrefix("/") ? String(path.dropFirst()) : path
        #else
            return path
        #endif
    }
}
