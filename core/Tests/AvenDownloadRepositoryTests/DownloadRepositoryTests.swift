import AvenCore
import AvenDownloadRepository
import Foundation
import XCTest

final class DownloadRepositoryTests: XCTestCase {

    #if os(Windows)
        func testSharedDownloadPathKeepsIdentityAndRejectsReplacement() throws {
            let directory = try directory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let repository = try DownloadRepository(url: directory.appendingPathComponent("downloads.sqlite"))
            let profile = UUID(), guid = UUID()
            let path = #"\\server\share\Downloads\file.txt"#
            XCTAssertFalse(DownloadRepository.isAbsolutePath(path))
            XCTAssertTrue(DownloadRepository.isAbsolutePath(path, allowNetwork: true))
            for invalid in [
                #"\\.\pipe\file"#, #"\\?\UNC\server\share\file"#, #"\\server\share"#,
                #"\\server\share\..\file"#, #"\\server\share\file:stream"#,
            ] {
                XCTAssertFalse(DownloadRepository.isAbsolutePath(invalid, allowNetwork: true))
            }
            let record = DownloadRecord(
                id: guid.uuidString, profile: profile, name: "file.txt", path: path,
                source: "https://example.test/file", mime: "text/plain", state: .complete, started: Date())
            try repository.upsert([.init(record, kind: .document, currentIdentity: "shared-original")], in: profile)
            let rows = try repository.search(DownloadFilter())
            XCTAssertEqual(rows.map(\.path), [path])
            XCTAssertTrue(
                try repository.checkLibraryFile(
                    id: rows[0].id, in: profile, at: path, observation: .present(identity: "shared-original")))
            XCTAssertFalse(
                try repository.checkLibraryFile(
                    id: rows[0].id, in: profile, at: path, observation: .present(identity: "replacement")))
            XCTAssertTrue(try repository.search(DownloadFilter()).isEmpty)
        }
    #endif
    func testMediaAllowlistCaptureIdentityAndStableCrossProfilePagination() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = try DownloadRepository(url: directory.appendingPathComponent("media.sqlite"))
        let personal = UUID(), work = UUID(), deleted = UUID()
        let first = entry(UUID(), profile: personal, name: "photo.png")
        let second = entry(UUID(), profile: work, name: "work.png")
        let excluded = entry(UUID(), profile: deleted, name: "foreign.png")
        try owner.upsert([.init(first.record, kind: .image)], in: personal)
        try owner.upsert([.init(second.record, kind: .image)], in: work)
        try owner.upsert([.init(excluded.record, kind: .image)], in: deleted)
        var capture = first.record
        capture.id = "capture:" + UUID().uuidString
        capture.name = "Screenshot.png"
        capture.path = enginePath("Screenshot.png", in: directory)
        capture.state = .complete
        try owner.upsert([.init(capture, kind: .image, currentIdentity: "verified-capture")], in: personal)
        var filter = DownloadFilter()
        filter.mediaOnly = true
        let a = try owner.searchRows(filter, before: nil, limit: 1, profiles: [personal, work])
        let b = try owner.searchRows(
            filter, before: (a[0].record.id, a[0].record.started), limit: 1, profiles: [personal, work])
        let c = try owner.searchRows(
            filter, before: (b[0].record.id, b[0].record.started), limit: 1, profiles: [personal, work])
        let records = (a + b + c).map(\.record)
        XCTAssertEqual(Set(records.map(\.id)).count, 3)
        XCTAssertEqual(Set(records.map(\.profile)), [personal, work])
        XCTAssertTrue(records.contains(where: { $0.id == capture.id }))
        XCTAssertTrue(try owner.searchRows(filter, before: nil, limit: 80, profiles: []).isEmpty)
        filter.profile = deleted
        XCTAssertTrue(try owner.searchRows(filter, before: nil, limit: 80, profiles: [personal, work]).isEmpty)
        filter.profile = nil
        filter.state = .complete
        XCTAssertEqual(
            try owner.searchRows(filter, before: nil, limit: 80, profiles: [personal, work]).map(\.record.id),
            [capture.id])
        XCTAssertNil(try owner.record(id: capture.id, in: work))
        XCTAssertTrue(
            try owner.checkLibraryFile(
                id: capture.id, in: personal, at: capture.path, observation: .present(identity: "verified-capture")))
        XCTAssertFalse(
            try owner.checkLibraryFile(id: capture.id, in: personal, at: capture.path, observation: .unverified))
        XCTAssertNotNil(try owner.record(id: capture.id, in: personal))
        XCTAssertFalse(
            try owner.checkLibraryFile(
                id: capture.id, in: personal, at: capture.path, observation: .present(identity: "replacement")))
        XCTAssertNil(try owner.record(id: capture.id, in: personal))
        XCTAssertThrowsError(
            try owner.upsert([.init(capture, kind: .document, currentIdentity: "replacement")], in: personal))
        XCTAssertThrowsError(try owner.upsert([.init(capture, kind: .image, currentIdentity: "replacement")], in: work))
        try owner.remove(id: capture.id, in: personal)
        filter.state = nil
        filter.mediaOnly = false
        XCTAssertEqual(try owner.searchRows(filter, before: nil, limit: 80, profiles: [personal, work]).count, 2)
    }

    func testUnverifiedCompletionRemainsTerminalAndCanBeVerifiedLater() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try DownloadRepository(url: directory.appendingPathComponent("terminal.sqlite"))
        let profile = UUID(), guid = UUID()
        let active = entry(guid, profile: profile, name: "locked.txt", path: enginePath("locked.txt", in: directory))
        try repository.upsert([active], in: profile)
        var completed = active.record
        completed.state = .complete
        try repository.upsert([.init(completed, kind: .document)], in: profile)
        XCTAssertTrue(try repository.search(DownloadFilter()).isEmpty)
        let id = profile.uuidString + ":" + guid.uuidString
        XCTAssertEqual(try repository.record(id: id, in: profile, includeUnavailable: true)?.state, .complete)
        XCTAssertNil(try repository.record(id: id, in: profile))
        try repository.upsert([.init(completed, kind: .document, currentIdentity: "original")], in: profile)
        XCTAssertEqual(try repository.search(DownloadFilter()).map(\.state), [.complete])
        XCTAssertTrue(
            try repository.checkLibraryFile(
                id: id, in: profile, at: completed.path, observation: .present(identity: "original")))
        XCTAssertFalse(try repository.checkLibraryFile(id: id, in: profile, at: completed.path, observation: .missing))
        XCTAssertEqual(try repository.record(id: id, in: profile, includeUnavailable: true)?.state, .complete)
        try repository.upsert([.init(completed, kind: .document, currentIdentity: "original")], in: profile)
        XCTAssertNil(try repository.record(id: id, in: profile))
        XCTAssertTrue(try repository.search(DownloadFilter()).isEmpty)
    }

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
