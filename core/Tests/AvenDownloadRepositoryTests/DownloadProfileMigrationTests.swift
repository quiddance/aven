import AvenCore
@testable import AvenDownloadRepository
import AvenSystemSQLite
import Foundation
import XCTest
#if os(Windows)
    import WinSDK
#endif
#if compiler(>=6.3)
    import AvenDownloadRepositoryBridge
#endif
// WinSQLite also exports the Windows RPC UUID.
// swiftlint:disable:next duplicate_imports
import struct Foundation.UUID

final class DownloadProfileMigrationTests: XCTestCase {
    func testEmptyDefaultPreservesAndRebindsExistingProfileCatalog() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID(), foreign = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        var download = record(profile: profile), capture = record(profile: profile, name: "capture.png")
        download.path = root + "/download.txt"
        download.state = .complete
        capture.id = "capture:" + UUID().uuidString
        capture.path = root + "/capture.png"
        capture.state = .complete
        var external = record(profile: profile, name: "external.txt")
        external.path = path(fixture.root.appendingPathComponent("external.txt"))
        external.state = .complete
        try fixture.destination.upsert(
            [
                .init(download, kind: .document, currentIdentity: "old-download"),
                .init(capture, kind: .image, currentIdentity: "old-capture"),
                .init(external, kind: .document, currentIdentity: "external"),
            ], in: profile)
        try fixture.destination.upsert([.init(record(profile: foreign), kind: .document)], in: foreign)
        try fixture.destination.db.write("UPDATE downloads SET bookmark=?", [.data(Data([0, 255, 42]))])
        try fixture.destination.db.write(
            "UPDATE downloads SET name=CAST(X'610062' AS TEXT) WHERE profile=?", [.text(foreign.uuidString)])
        try fixture.destination.db.write(
            "UPDATE downloads SET name=CAST(X'630064' AS TEXT) WHERE path=?", [.text(external.path)])
        try fixture.source.upsert([.init(record(profile: foreign), kind: .document)], in: foreign)
        let sourceForeign = try rows(fixture.source.db, foreign)
        let targetForeign = try rows(fixture.destination.db, foreign)
        let original = try rows(fixture.destination.db, profile)
        var expected = original
        for index in expected.indices {
            if expected[index][7] == .text(download.path) { expected[index][10] = .text("new-download") }
            if expected[index][7] == .text(capture.path) { expected[index][10] = .text("new-capture") }
        }
        let bindings: [DownloadRepository.FileRebinding] = [
            .init(
                sourcePath: download.path, sourceIdentity: "old-download", destinationPath: download.path,
                destinationIdentity: "new-download"),
            .init(
                sourcePath: capture.path, sourceIdentity: "old-capture", destinationPath: capture.path,
                destinationIdentity: "new-capture"),
        ]
        try fixture.source.copyProfile(
            profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
            rebindings: bindings)
        XCTAssertEqual(try rows(fixture.destination.db, profile), expected)
        XCTAssertEqual(try rows(fixture.destination.db, foreign), targetForeign)
        try fixture.source.copyProfile(
            profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
            rebindings: bindings)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        XCTAssertEqual(try rows(fixture.destination.db, profile), expected)
        XCTAssertEqual(try rows(fixture.source.db, foreign), sourceForeign)
        XCTAssertEqual(try rows(fixture.destination.db, foreign), targetForeign)
    }

    func testDisjointDefaultAndExistingRowsMergeWithEqualDuplicateAndDurableRetry() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        var sourceOnly = record(profile: profile, name: "source.txt")
        var shared = record(profile: profile, name: "shared.txt")
        var targetOnly = record(profile: profile, name: "target.txt")
        sourceOnly.path = root + "/source.txt"
        shared.path = root + "/shared.txt"
        targetOnly.path = root + "/target.txt"
        sourceOnly.state = .complete
        shared.state = .complete
        targetOnly.state = .complete
        try fixture.source.upsert(
            [
                .init(sourceOnly, kind: .document, currentIdentity: "old-source"),
                .init(shared, kind: .document, currentIdentity: "old-shared"),
            ], in: profile)
        try fixture.destination.upsert(
            [
                .init(targetOnly, kind: .document, currentIdentity: "old-target")
            ], in: profile)
        // A duplicated stored row has identical bytes; independent JSON encoders may reorder keys.
        let sharedRow = try XCTUnwrap(try rows(fixture.source.db, profile).first { $0[7] == .text(shared.path) })
        try fixture.destination.db.write("INSERT INTO downloads VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", sharedRow)
        XCTAssertEqual(try rows(fixture.destination.db, profile).first { $0[7] == .text(shared.path) }, sharedRow)
        let sourceIdentity = try fixture.source.migrationIdentity()
        try fixture.destination.db.write("UPDATE repository_identity SET value=?", [.text(sourceIdentity.uuidString)])
        let originalSource = try rows(fixture.source.db, profile)
        let originalTarget = try rows(fixture.destination.db, profile)
        let bindings: [DownloadRepository.FileRebinding] = [
            .init(
                sourcePath: sourceOnly.path, sourceIdentity: "old-source", destinationPath: sourceOnly.path,
                destinationIdentity: "new-source"),
            .init(
                sourcePath: shared.path, sourceIdentity: "old-shared", destinationPath: shared.path,
                destinationIdentity: "new-shared"),
            .init(
                sourcePath: targetOnly.path, sourceIdentity: "old-target", destinationPath: targetOnly.path,
                destinationIdentity: "new-target"),
        ]
        let reader = try DownloadSQLite(fixture.destinationURL)
        try reader.execute("BEGIN")
        _ = try rows(reader, profile)
        XCTAssertThrowsError(
            try fixture.source.copyProfile(
                profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
                rebindings: bindings)
        ) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertEqual(try rows(fixture.source.db, profile), originalSource)
        try reader.execute("ROLLBACK")
        for _ in 0..<2 {
            try fixture.source.copyProfile(
                profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
                rebindings: bindings)
        }
        let merged = try rows(fixture.destination.db, profile)
        XCTAssertEqual(merged.count, 3)
        for var row in originalSource + originalTarget {
            if row[7] == .text(sourceOnly.path) { row[10] = .text("new-source") }
            if row[7] == .text(shared.path) { row[10] = .text("new-shared") }
            if row[7] == .text(targetOnly.path) { row[10] = .text("new-target") }
            XCTAssertTrue(merged.contains(row))
        }
        try fixture.destination.db.write(
            "UPDATE downloads SET available=0 WHERE path=?", [.text(targetOnly.path)])
        XCTAssertThrowsError(try fixture.source.retireProfile(profile, copiedTo: fixture.destination))
        XCTAssertEqual(try rows(fixture.source.db, profile), originalSource)
        try fixture.destination.db.write(
            "UPDATE downloads SET available=1 WHERE path=?", [.text(targetOnly.path)])
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        XCTAssertTrue(try rows(fixture.source.db, profile).isEmpty)
        XCTAssertEqual(try rows(fixture.destination.db, profile), merged)
    }

    func testExistingCatalogGUIDConflictRefusesBeforeAnyRebinding() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        let common = record(profile: profile)
        var conflicting = common
        conflicting.received = 99
        var targetOnly = record(profile: profile)
        targetOnly.path = root + "/existing.txt"
        targetOnly.state = .complete
        try fixture.source.upsert([.init(common, kind: .document)], in: profile)
        try fixture.destination.upsert(
            [
                .init(conflicting, kind: .document),
                .init(targetOnly, kind: .document, currentIdentity: "old"),
            ], in: profile)
        let source = try rows(fixture.source.db, profile)
        let target = try rows(fixture.destination.db, profile)
        XCTAssertThrowsError(
            try fixture.source.copyProfile(
                profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
                rebindings: [
                    .init(
                        sourcePath: targetOnly.path, sourceIdentity: "old", destinationPath: targetOnly.path,
                        destinationIdentity: "new")
                ]))
        XCTAssertEqual(try rows(fixture.source.db, profile), source)
        XCTAssertEqual(try rows(fixture.destination.db, profile), target)
    }

    func testExistingCatalogReceiptBindsOriginalRowsAndDestinationIdentity() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        var targetOnly = record(profile: profile)
        targetOnly.path = root + "/existing.txt"
        targetOnly.state = .complete
        try fixture.destination.upsert([.init(targetOnly, kind: .document, currentIdentity: "old")], in: profile)
        let binding = DownloadRepository.FileRebinding(
            sourcePath: targetOnly.path, sourceIdentity: "old", destinationPath: targetOnly.path,
            destinationIdentity: "new")
        try fixture.source.copyProfile(
            profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
            rebindings: [binding])
        let expected = try rows(fixture.destination.db, profile)
        XCTAssertThrowsError(
            try fixture.source.copyProfile(
                profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
                rebindings: [
                    .init(
                        sourcePath: targetOnly.path, sourceIdentity: "old", destinationPath: targetOnly.path,
                        destinationIdentity: "other-new")
                ]))
        let destinationIdentity = try fixture.destination.migrationIdentity()
        try fixture.destination.db.write("UPDATE repository_identity SET value=?", [.text(UUID().uuidString)])
        XCTAssertThrowsError(try fixture.source.retireProfile(profile, copiedTo: fixture.destination))
        try fixture.destination.db.write(
            "UPDATE repository_identity SET value=?", [.text(destinationIdentity.uuidString)])
        XCTAssertEqual(try rows(fixture.destination.db, profile), expected)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        XCTAssertEqual(try rows(fixture.destination.db, profile), expected)
    }

    func testPendingReceiptWithoutOriginalDestinationRemainsCompatible() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        try copy(fixture, profile)
        let saved = try XCTUnwrap(
            fixture.destination.db.first(
                "SELECT payload FROM profile_migration_receipts WHERE profile=?", [.text(profile.uuidString)],
                map: DownloadSQLite.values))
        guard case .data(let data) = saved[0],
            var payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return XCTFail("Expected a JSON receipt blob") }
        payload.removeValue(forKey: "originalDestination")
        payload.removeValue(forKey: "destinationIdentity")
        try fixture.destination.db.write(
            "UPDATE profile_migration_receipts SET payload=? WHERE profile=?",
            [.data(try JSONSerialization.data(withJSONObject: payload)), .text(profile.uuidString)])
        let expected = try rows(fixture.destination.db, profile)
        try copy(fixture, profile)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        XCTAssertTrue(try rows(fixture.source.db, profile).isEmpty)
        XCTAssertEqual(try rows(fixture.destination.db, profile), expected)
    }

    func testRawSQLiteEmbeddedNulTextCopiesWithoutTruncationAndInvalidUTF8Refuses() throws {
        for value in ["610062", "80"] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let profile = UUID()
            try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
            let raw = try DownloadSQLite(fixture.sourceURL)
            try raw.execute("UPDATE downloads SET name=CAST(X'\(value)' AS TEXT)")
            if value == "610062" {
                try copy(fixture, profile)
                XCTAssertEqual(try rows(raw, profile), try rows(DownloadSQLite(fixture.destinationURL), profile))
                XCTAssertEqual(
                    try DownloadSQLite(fixture.destinationURL).first(
                        "SELECT hex(name) FROM downloads", [],
                        map: {
                            DownloadSQLite.text($0, 0)
                        }), value)
                try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
            } else {
                XCTAssertThrowsError(try copy(fixture, profile))
                XCTAssertTrue(try rows(DownloadSQLite(fixture.destinationURL), profile).isEmpty)
            }
            if value == "80" {
                XCTAssertEqual(
                    try raw.first("SELECT hex(name) FROM downloads", [], map: { DownloadSQLite.text($0, 0) }), value)
            }
        }
    }

    func testCopyDurabilityBarrierBusyKeepsSourceAndIdenticalRetryCompletes() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        let original = try rows(DownloadSQLite(fixture.sourceURL), profile)
        try fixture.destination.db.execute("PRAGMA synchronous=OFF")
        let reader = try DownloadSQLite(fixture.destinationURL)
        try reader.execute("BEGIN")
        _ = try rows(reader, profile)
        XCTAssertThrowsError(try copy(fixture, profile)) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertEqual(try rows(DownloadSQLite(fixture.sourceURL), profile), original)
        XCTAssertEqual(try rows(DownloadSQLite(fixture.destinationURL), profile), original)
        XCTAssertEqual(
            try fixture.destination.db.first("PRAGMA synchronous", [], map: DownloadSQLite.values), [.integer(2)])
        try reader.execute("ROLLBACK")
        try copy(fixture, profile)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
    }

    func testWholeCopiedDatabaseRebindPreservesAllOtherRowsAndFields() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID(), foreign = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        var inside = record(profile: profile), capture = record(profile: profile, name: "capture.png")
        inside.path = root + "/inside.txt"
        inside.state = .complete
        capture.id = "capture:" + UUID().uuidString
        capture.path = root + "/capture.png"
        capture.state = .complete
        var external = record(profile: profile, name: "external.txt")
        external.path = path(fixture.root.appendingPathComponent("external.txt"))
        external.state = .complete
        try fixture.source.upsert(
            [
                .init(inside, kind: .document, currentIdentity: "old-inside"),
                .init(capture, kind: .image, currentIdentity: "old-capture"),
                .init(external, kind: .document, currentIdentity: "external"),
            ], in: profile)
        try fixture.source.upsert([.init(record(profile: foreign), kind: .document)], in: foreign)
        try fixture.source.db.write("UPDATE downloads SET bookmark=?", [.data(Data([0, 255, 17]))])
        let (source, destination) = try copiedRepositories(fixture)
        let original = try source.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values)
        let bindings: [DownloadRepository.FileRebinding] = [
            .init(
                sourcePath: inside.path, sourceIdentity: "old-inside", destinationPath: inside.path,
                destinationIdentity: "new-inside"),
            .init(
                sourcePath: capture.path, sourceIdentity: "old-capture", destinationPath: capture.path,
                destinationIdentity: "new-capture"),
        ]
        try source.rebindCopiedProfile(
            profile, to: destination, sourceRoot: root, destinationRoot: root, rebindings: bindings)
        let rebound = try destination.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values)
        var expected = original
        for index in expected.indices {
            if expected[index][7] == .text(inside.path) { expected[index][10] = .text("new-inside") }
            if expected[index][7] == .text(capture.path) { expected[index][10] = .text("new-capture") }
        }
        XCTAssertEqual(rebound, expected)
        XCTAssertEqual(
            try source.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values), original)
        XCTAssertNotEqual(try source.migrationIdentity(), try destination.migrationIdentity())
        try source.rebindCopiedProfile(
            profile, to: destination, sourceRoot: root, destinationRoot: root, rebindings: bindings)
        try source.drainAndClose()
        try destination.drainAndClose()
    }

    func testWholeCopiedDatabaseRebindRefusesChangedForeignRowsAndWrongIdentity() throws {
        for change in ["foreign", "identity"] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let profile = UUID(), foreign = UUID()
            try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
            try fixture.source.upsert([.init(record(profile: foreign), kind: .document)], in: foreign)
            let (source, destination) = try copiedRepositories(fixture)
            if change == "foreign" {
                try destination.db.write(
                    "UPDATE downloads SET available=0 WHERE profile=?", [.text(foreign.uuidString)])
            } else {
                try destination.db.write("UPDATE repository_identity SET value=?", [.text(UUID().uuidString)])
            }
            let original = try source.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values)
            let target = try destination.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values)
            let targetIdentity = try destination.migrationIdentity()
            XCTAssertThrowsError(
                try source.rebindCopiedProfile(
                    profile, to: destination, sourceRoot: path(fixture.root),
                    destinationRoot: path(fixture.root), rebindings: []))
            XCTAssertEqual(
                try source.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values), original)
            XCTAssertEqual(
                try destination.db.rows("SELECT * FROM downloads ORDER BY id", [], map: DownloadSQLite.values), target)
            XCTAssertEqual(try destination.migrationIdentity(), targetIdentity)
        }
    }

    func testWholeCopiedDatabaseRebindRefusesSamePhysicalFileAndHardlink() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let root = path(fixture.root)
        let alias = try DownloadRepository(url: fixture.sourceURL)
        XCTAssertThrowsError(
            try fixture.source.rebindCopiedProfile(
                profile, to: alias, sourceRoot: root, destinationRoot: root,
                rebindings: []))
        try alias.drainAndClose()
        let link = fixture.root.appendingPathComponent("hardlink.sqlite")
        #if os(Windows)
            let linkPath = Array(path(link).utf16) + [WCHAR(0)]
            let sourcePath = Array(path(fixture.sourceURL).utf16) + [WCHAR(0)]
            let created = linkPath.withUnsafeBufferPointer { target in
                sourcePath.withUnsafeBufferPointer { source in
                    CreateHardLinkW(target.baseAddress, source.baseAddress, nil)
                }
            }
            XCTAssertTrue(created, "CreateHardLinkW failed: \(GetLastError())")
        #else
            try FileManager.default.linkItem(at: fixture.sourceURL, to: link)
        #endif
        let hardlink = try DownloadRepository(url: link)
        XCTAssertThrowsError(
            try fixture.source.rebindCopiedProfile(
                profile, to: hardlink, sourceRoot: root, destinationRoot: root,
                rebindings: []))
        try hardlink.drainAndClose()
    }

    func testWholeCopiedDatabaseRebindBarrierBusyHasDurableRetryProof() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        var inside = record(profile: profile)
        inside.path = root + "/inside.txt"
        inside.state = .complete
        try fixture.source.upsert([.init(inside, kind: .document, currentIdentity: "old")], in: profile)
        let (source, destination) = try copiedRepositories(fixture)
        let original = try rows(source.db, profile)
        try destination.db.execute("PRAGMA synchronous=OFF")
        let binding = DownloadRepository.FileRebinding(
            sourcePath: inside.path, sourceIdentity: "old", destinationPath: inside.path, destinationIdentity: "new")
        let reader = try DownloadSQLite(fixture.destinationURL)
        try reader.execute("BEGIN")
        _ = try rows(reader, profile)
        XCTAssertThrowsError(
            try source.rebindCopiedProfile(
                profile, to: destination, sourceRoot: root, destinationRoot: root,
                rebindings: [binding])
        ) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertEqual(try rows(source.db, profile), original)
        try reader.execute("ROLLBACK")
        try source.rebindCopiedProfile(
            profile, to: destination, sourceRoot: root, destinationRoot: root,
            rebindings: [binding])
        XCTAssertEqual(
            try destination.record(guid: XCTUnwrap(UUID(uuidString: inside.id)), in: profile)?.fileIdentity, "new")
    }

    func testFullRowsCapturesIdempotenceAndCurrentPlaintextRetirement() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID(), ordinary = UUID()
        let marker = "privateuniquemarker" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let ordinaryMarker = "ordinarypreservedmarker"
        var records = (0..<5).map { record(profile: profile, name: "\(marker)\($0).txt") }
        records[0].received = 123
        records[0].total = 999
        records[0].speed = 42
        records[0].paused = true
        records[0].canResume = true
        records[1].state = .cancelled
        records[2].state = .interrupted
        records[2].canResume = true
        records[3].state = .complete
        records[3].blocked = true
        records[4].state = .complete
        records[4].path = path(fixture.root.appendingPathComponent("missing.txt"))
        try fixture.source.upsert(records.map { .init($0, kind: .document) }, in: profile)
        var capture = record(profile: profile, name: "\(marker).png")
        capture.id = "capture:" + UUID().uuidString
        capture.path = path(fixture.root.appendingPathComponent("capture.png"))
        capture.mime = "image/png"
        capture.state = .complete
        try fixture.source.upsert([.init(capture, kind: .image, currentIdentity: "capture-file")], in: profile)
        try fixture.source.upsert(
            [.init(record(profile: ordinary, name: ordinaryMarker), kind: .document)], in: ordinary)
        let inspect = try DownloadSQLite(fixture.sourceURL)
        try inspect.write(
            "UPDATE downloads SET bookmark=? WHERE profile=?", [.data(Data([0, 255, 42])), .text(profile.uuidString)])
        let original = try rows(inspect, profile)
        let ordinaryRows = try rows(inspect, ordinary)
        try copy(fixture, profile)
        XCTAssertEqual(try rows(DownloadSQLite(fixture.destinationURL), profile), original)
        try copy(fixture, profile)
        XCTAssertEqual(try rows(DownloadSQLite(fixture.destinationURL), profile), original)
        XCTAssertEqual(try rows(inspect, profile), original)
        var filter = DownloadFilter()
        filter.query = marker
        filter.profile = profile
        XCTAssertEqual(try fixture.destination.search(filter).count, 4)
        filter.mediaOnly = true
        XCTAssertEqual(try fixture.destination.search(filter).map(\.id), [capture.id])
        try fixture.source.upsert(
            [.init(record(profile: ordinary, name: ordinaryMarker + "new"), kind: .document)], in: ordinary)
        let updatedOrdinary = try rows(inspect, ordinary)
        XCTAssertEqual(updatedOrdinary.count, ordinaryRows.count + 1)
        try fixture.source.db.execute("PRAGMA synchronous=OFF")
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        XCTAssertEqual(try fixture.source.db.first("PRAGMA synchronous", [], map: DownloadSQLite.values), [.integer(2)])
        XCTAssertTrue(try rows(inspect, profile).isEmpty)
        XCTAssertEqual(try rows(inspect, ordinary), updatedOrdinary)
        XCTAssertEqual(try rows(DownloadSQLite(fixture.destinationURL), profile), original)
        XCTAssertTrue(try fixture.source.search(filter).isEmpty)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        let receipt = try XCTUnwrap(
            DownloadSQLite(fixture.destinationURL).first(
                "SELECT payload FROM profile_migration_receipts WHERE profile=?", [.text(profile.uuidString)],
                map: DownloadSQLite.values))
        guard case .data(let receiptData) = receipt[0] else { return XCTFail("Receipt must remain a blob") }
        XCTAssertNil(receiptData.range(of: Data(marker.utf8)))
        try fixture.destination.upsert(
            [.init(record(profile: profile, name: "after-unlock.txt"), kind: .document)], in: profile)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        for suffix in ["", "-wal"] {
            let url = URL(fileURLWithPath: path(fixture.sourceURL) + suffix)
            if FileManager.default.fileExists(atPath: url.path) {
                let bytes = try Data(contentsOf: url)
                XCTAssertNil(bytes.range(of: Data(marker.utf8)), "Current source SQLite files retain private marker")
            }
        }
        XCTAssertNotNil(try Data(contentsOf: fixture.sourceURL).range(of: Data(ordinaryMarker.utf8)))
        let fts = try inspect.rows(
            "SELECT rowid FROM download_search WHERE download_search MATCH ?", [.text(marker)],
            map: DownloadSQLite.values)
        XCTAssertTrue(fts.isEmpty)
    }

    func testFreshEncryptedProfileNeedsNoCopyButUncopiedSourceRowsRefuseRetirement() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        try fixture.destination.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        XCTAssertThrowsError(try fixture.source.retireProfile(profile, copiedTo: fixture.destination))
    }

    func testNoRetirementWithoutReceiptAndRefusesChangedSourceOrDestination() throws {
        for changed in ["source", "destination", "missing", "extra", "other-database"] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let profile = UUID()
            let original = record(profile: profile)
            try fixture.source.upsert([.init(original, kind: .document)], in: profile)
            XCTAssertThrowsError(try fixture.source.retireProfile(profile, copiedTo: fixture.destination))
            try copy(fixture, profile)
            var update = original
            update.received = 10
            switch changed {
            case "source": try fixture.source.upsert([.init(update, kind: .document)], in: profile)
            case "destination": try fixture.destination.upsert([.init(update, kind: .document)], in: profile)
            case "missing": try fixture.source.remove(guid: try XCTUnwrap(UUID(uuidString: original.id)), in: profile)
            case "extra": try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
            default: break
            }
            let source: DownloadRepository
            if changed == "other-database" {
                source = try DownloadRepository(url: fixture.root.appendingPathComponent("unrelated.sqlite"))
                try source.upsert([.init(original, kind: .document)], in: profile)
            } else {
                source = fixture.source
            }
            let sourceRows = try source.search(DownloadFilter())
            XCTAssertThrowsError(try source.retireProfile(profile, copiedTo: fixture.destination), changed)
            XCTAssertEqual(try source.search(DownloadFilter()), sourceRows)
            if changed != "other-database" {
                XCTAssertThrowsError(try copy(fixture, profile), changed)
            }
        }
    }

    func testConflictingOrBusyDestinationLeavesSourceIntact() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let value = record(profile: profile)
        try fixture.source.upsert([.init(value, kind: .document)], in: profile)
        let sourceDB = try DownloadSQLite(fixture.sourceURL)
        let original = try rows(sourceDB, profile)
        let writer = try DownloadSQLite(fixture.destinationURL)
        try writer.execute("BEGIN IMMEDIATE")
        XCTAssertThrowsError(try copy(fixture, profile)) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertEqual(try rows(sourceDB, profile), original)
        try writer.execute("ROLLBACK")
        var conflict = value
        conflict.received = 99
        try fixture.destination.upsert([.init(conflict, kind: .document)], in: profile)
        XCTAssertThrowsError(try copy(fixture, profile))
        XCTAssertEqual(try rows(sourceDB, profile), original)
        XCTAssertEqual(try fixture.destination.search(DownloadFilter()).first?.received, 99)
    }

    func testVerifiedInsideCopyRebindsAndExternalBindingStaysIdentical() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let oldRoot = path(fixture.root.appendingPathComponent("Profile"))
        let newRoot = path(fixture.root.appendingPathComponent("Mounted"))
        var inside = record(profile: profile, name: "inside.txt")
        inside.path = oldRoot + "/inside.txt"
        inside.state = .complete
        var external = record(profile: profile, name: "external.txt")
        external.path = path(fixture.root.appendingPathComponent("external.txt"))
        external.state = .complete
        try fixture.source.upsert(
            [
                .init(inside, kind: .document, currentIdentity: "old-inside"),
                .init(external, kind: .document, currentIdentity: "external-unchanged"),
            ], in: profile)
        let binding = DownloadRepository.FileRebinding(
            sourcePath: inside.path, sourceIdentity: "old-inside", destinationPath: newRoot + "/inside.txt",
            destinationIdentity: "new-inside")
        let rejected = DownloadRepository.FileRebinding(
            sourcePath: external.path, sourceIdentity: "external-unchanged", destinationPath: newRoot + "/external.txt",
            destinationIdentity: "unrelated")
        XCTAssertThrowsError(
            try fixture.source.copyProfile(
                profile, to: fixture.destination, sourceRoot: oldRoot, destinationRoot: newRoot,
                rebindings: [rejected]))
        try fixture.source.copyProfile(
            profile, to: fixture.destination, sourceRoot: oldRoot, destinationRoot: newRoot,
            rebindings: [binding])
        let migrated = try fixture.destination.record(guid: try XCTUnwrap(UUID(uuidString: inside.id)), in: profile)
        XCTAssertEqual(migrated?.path, binding.destinationPath)
        XCTAssertEqual(migrated?.fileIdentity, binding.destinationIdentity)
        let unchanged = try fixture.destination.record(guid: try XCTUnwrap(UUID(uuidString: external.id)), in: profile)
        XCTAssertEqual(unchanged?.path, external.path)
        XCTAssertEqual(unchanged?.fileIdentity, "external-unchanged")
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
    }

    func testSameCanonicalPathRebindRequiresMatchingOldIdentity() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        let root = path(fixture.root.appendingPathComponent("Profile"))
        var value = record(profile: profile)
        value.path = root + "/file.txt"
        value.state = .complete
        try fixture.source.upsert([.init(value, kind: .document, currentIdentity: "old")], in: profile)
        try fixture.source.copyProfile(
            profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
            rebindings: [
                .init(
                    sourcePath: value.path, sourceIdentity: "old", destinationPath: value.path,
                    destinationIdentity: "new")
            ])
        XCTAssertEqual(
            try fixture.destination.record(guid: try XCTUnwrap(UUID(uuidString: value.id)), in: profile)?.fileIdentity,
            "new")
        XCTAssertThrowsError(
            try fixture.source.copyProfile(
                profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
                rebindings: [
                    .init(
                        sourcePath: value.path, sourceIdentity: "replacement", destinationPath: value.path,
                        destinationIdentity: "new")
                ]))
    }

    func testCheckedCloseRefusesPinnedReaderAndRetryClosesAllOperations() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        let reader = try DownloadSQLite(fixture.sourceURL)
        try reader.execute("BEGIN")
        _ = try rows(reader, profile)
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        XCTAssertThrowsError(try fixture.source.drainAndClose()) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertEqual(try fixture.source.search(DownloadFilter()).count, 2)
        try reader.execute("ROLLBACK")
        try fixture.source.drainAndClose()
        XCTAssertThrowsError(try fixture.source.search(DownloadFilter()))
        XCTAssertThrowsError(try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile))
        XCTAssertThrowsError(try fixture.source.drainAndClose())
    }

    func testCheckedCloseRefusesUnfinalizedStatementAndRetainsConnection() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var pending: OpaquePointer?
        _ = try fixture.source.db.first("SELECT 1", []) { statement in
            XCTAssertEqual(sqlite3_prepare_v2(sqlite3_db_handle(statement), "SELECT 1", -1, &pending, nil), SQLITE_OK)
        }
        XCTAssertThrowsError(try fixture.source.drainAndClose()) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertTrue(try fixture.source.search(DownloadFilter()).isEmpty)
        XCTAssertEqual(sqlite3_finalize(pending), SQLITE_OK)
        try fixture.source.drainAndClose()
    }

    func testUnavailableCloseDoesNotRequireCheckpointAndInvalidatesConsumedConnection() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID()
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        let reader = try DownloadSQLite(fixture.sourceURL)
        try reader.execute("BEGIN")
        _ = try rows(reader, profile)
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        XCTAssertThrowsError(try fixture.source.drainAndClose()) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        try fixture.source.closeUnavailable()
        XCTAssertThrowsError(try fixture.source.search(DownloadFilter()))
        XCTAssertThrowsError(try fixture.source.closeUnavailable())
        try reader.execute("ROLLBACK")
    }

    func testRetirementBusyAfterDeletionIsRetriableButMissingRowsWithoutMarkerAreNot() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let profile = UUID(), ordinary = UUID()
        try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
        try copy(fixture, profile)
        let reader = try DownloadSQLite(fixture.sourceURL)
        try reader.execute("BEGIN")
        _ = try rows(reader, profile)
        try fixture.source.upsert([.init(record(profile: ordinary), kind: .document)], in: ordinary)
        XCTAssertThrowsError(try fixture.source.retireProfile(profile, copiedTo: fixture.destination)) { error in
            XCTAssertEqual(error as? DownloadRepository.Failure, .sqlite(SQLITE_BUSY))
        }
        XCTAssertTrue(try rows(DownloadSQLite(fixture.sourceURL), profile).isEmpty)
        try reader.execute("ROLLBACK")
        try fixture.source.retireProfile(profile, copiedTo: fixture.destination)
        XCTAssertEqual(try fixture.source.search(DownloadFilter()).map(\.profile), [ordinary])
    }

    #if compiler(>=6.3)
        func testUnavailableCloseABIRetainsBusyOwnerUntilStatementFinalizes() throws {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let profile = UUID()
            try fixture.source.upsert([.init(record(profile: profile), kind: .document)], in: profile)
            var handle: UnsafeMutableRawPointer? = Unmanaged.passRetained(fixture.source).toOpaque()
            defer { if let handle { closeDownloadRepository(handle) } }
            var pending: OpaquePointer?
            defer { if let pending { sqlite3_finalize(pending) } }
            _ = try fixture.source.db.first("SELECT 1", []) { statement in
                XCTAssertEqual(
                    sqlite3_prepare_v2(sqlite3_db_handle(statement), "SELECT 1", -1, &pending, nil), SQLITE_OK)
            }
            XCTAssertEqual(closeUnavailableDownloadRepository(handle), 3)
            XCTAssertEqual(try fixture.source.search(DownloadFilter()).count, 1)
            XCTAssertEqual(sqlite3_finalize(pending), SQLITE_OK)
            pending = nil
            XCTAssertEqual(closeUnavailableDownloadRepository(handle), 0)
            handle = nil
            XCTAssertThrowsError(try fixture.source.search(DownloadFilter()))
            XCTAssertEqual(closeUnavailableDownloadRepository(nil), 1)
        }

        func testCheckedCloseABIConsumesOnlySuccessfulOwner() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("owner.sqlite")
            var status: Int32 = -1
            var handle = path(url).withCString { openDownloadRepository($0, &status) }
            defer { if let handle { closeDownloadRepository(handle) } }
            XCTAssertEqual(status, 0)
            let pointer = try XCTUnwrap(handle)
            let retained = Unmanaged<DownloadRepository>.fromOpaque(pointer).takeUnretainedValue()
            let profile = UUID()
            try retained.upsert([.init(record(profile: profile), kind: .document)], in: profile)
            let reader = try DownloadSQLite(url)
            try reader.execute("BEGIN")
            _ = try rows(reader, profile)
            try retained.upsert([.init(record(profile: profile), kind: .document)], in: profile)
            XCTAssertEqual(drainAndCloseDownloadRepository(handle), 3)
            XCTAssertEqual(try retained.search(DownloadFilter()).count, 2)
            try reader.execute("ROLLBACK")
            XCTAssertEqual(drainAndCloseDownloadRepository(handle), 0)
            handle = nil
            XCTAssertThrowsError(try retained.search(DownloadFilter()))
            XCTAssertEqual(drainAndCloseDownloadRepository(nil), 1)
        }
    #endif

    private struct Fixture {
        let root: URL
        let sourceURL: URL
        let destinationURL: URL
        let source: DownloadRepository
        let destination: DownloadRepository
    }

    private func fixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let sourceURL = root.appendingPathComponent("ordinary.sqlite")
        let destinationURL = root.appendingPathComponent("vault.sqlite")
        return try Fixture(
            root: root, sourceURL: sourceURL, destinationURL: destinationURL,
            source: DownloadRepository(url: sourceURL), destination: DownloadRepository(url: destinationURL))
    }

    private func copiedRepositories(_ fixture: Fixture) throws -> (DownloadRepository, DownloadRepository) {
        try fixture.source.drainAndClose()
        try fixture.destination.drainAndClose()
        try FileManager.default.removeItem(at: fixture.destinationURL)
        try FileManager.default.copyItem(at: fixture.sourceURL, to: fixture.destinationURL)
        return try (DownloadRepository(url: fixture.sourceURL), DownloadRepository(url: fixture.destinationURL))
    }

    private func copy(_ fixture: Fixture, _ profile: UUID) throws {
        let root = path(fixture.root)
        try fixture.source.copyProfile(
            profile, to: fixture.destination, sourceRoot: root, destinationRoot: root,
            rebindings: [])
    }

    private func rows(_ db: DownloadSQLite, _ profile: UUID) throws -> [[DownloadSQLite.Value]] {
        try db.rows(
            "SELECT * FROM downloads WHERE profile=? ORDER BY id COLLATE BINARY", [.text(profile.uuidString)],
            map: DownloadSQLite.values)
    }

    private func record(profile: UUID, name: String = "file.txt") -> DownloadRecord {
        DownloadRecord(
            id: UUID().uuidString, profile: profile, name: name, path: "", source: "https://files.example.test/",
            mime: "text/plain", state: .running, started: Date(timeIntervalSince1970: 42))
    }

    private func path(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        #if os(Windows)
            return path.hasPrefix("/") ? String(path.dropFirst()) : path
        #else
            return path
        #endif
    }
}
