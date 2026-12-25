#if AVEN_FOLIO_SHARING && DEBUG
    import AvenCore
    import AvenKit
    import CAvenFolio
    import CryptoKit
    import SwiftUI
    import XCTest
    @testable import AvenUI

    @MainActor
    final class FolioOwnerRecoveryTests: XCTestCase {
        @MainActor private final class Service {
            var body = ""
            var revision = 0
            var lost: String?
            var offline = false
            var failSaveAfter: Int?
            var failBeforeWrite = false
            var delayed: String?
            var duringRead: (() -> Void)?
            var requests = [String]()
            let secret = SymmetricKey(size: .bits256)
            let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent(UUID().uuidString)
            var store: AvenStore?

            func close() {
                store?.shutdown()
                store = nil
                try? FileManager.default.removeItem(at: root)
            }

            func open() throws -> (FolioLibrary, FolioSharing) {
                store?.shutdown()
                let next = AvenStore(
                    engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
                store = next
                let library = try XCTUnwrap(next.folios)
                library.load()
                let vault = FolioShareVault(file: root.appendingPathComponent("sealed")) { [self] creating in
                    if creating, let remaining = failSaveAfter {
                        if remaining == 0 {
                            failSaveAfter = nil
                            throw ManagedError.storage
                        }
                        failSaveAfter = remaining - 1
                    }
                    return secret
                }
                let client = FolioSharing(
                    library: library, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                    accessible: { true }
                ) { [self] op, data in
                    requests.append(op)
                    if offline { throw ShareFailure.unavailable }
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    switch op {
                    case "read":
                        duringRead?()
                        duringRead = nil
                    case "publish", "write":
                        if op == "publish", revision > 0 { throw ShareFailure.busy }
                        if op == "write" && failBeforeWrite {
                            delayed = try XCTUnwrap(fields["body"] as? String)
                            throw ShareFailure.unavailable
                        }
                        if op == "write", let delayed {
                            self.delayed = nil
                            body = delayed
                            revision += 1
                            throw ManagedError.conflict
                        }
                        if op == "write" { XCTAssertEqual(fields["revision"] as? Int, revision) }
                        body = try XCTUnwrap(fields["body"] as? String)
                        revision += 1
                    case "unshare": body = ""
                    case "status":
                        return try JSONSerialization.data(withJSONObject: [
                            "revision": revision, "allowsEditors": false, "publicEdit": false,
                            "pending": [], "grants": [],
                        ])
                    default: XCTFail("Unexpected request \(op)")
                    }
                    if lost == op {
                        lost = nil
                        throw ShareFailure.unavailable
                    }
                    return try JSONSerialization.data(withJSONObject: ["body": body, "revision": revision])
                }
                return (library, client)
            }
        }

        func testLostPublicationAndWithdrawalAcrossRestart() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let id = try files.create(drawing: XCTUnwrap(FolioSession()).drawing)
            service.lost = "publish"
            do { _ = try await owner.publish(id, visibility: .invite); XCTFail() } catch ShareFailure.unavailable {}
            files.update(id, title: "Renamed offline")
            let (_, resumed) = try service.open()
            _ = try await resumed.publish(id, visibility: .invite)
            for _ in 0..<100 where service.revision < 2 { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(service.requests.filter { $0 == "publish" }.count, 1)
            let downloaded = try await resumed.download(id)
            XCTAssertEqual(downloaded.revision, 2)
            XCTAssertEqual(downloaded.document.title, "Renamed offline")
            service.lost = "unshare"
            do { try await resumed.makePrivate(id); XCTFail() } catch ShareFailure.unavailable {}
            let (again, pending) = try service.open()
            XCTAssertEqual(try pending.publication(id)?.withdrawalPending, true)
            let count = service.requests.count
            again.update(id, title: "Only on this Mac")
            do { try await pending.update(id); XCTFail() } catch ShareFailure.unavailable {}
            do { _ = try await pending.invite(id, editor: false); XCTFail() } catch ShareFailure.unavailable {}
            XCTAssertEqual(service.requests.count, count)
            try await pending.makePrivate(id)
            XCTAssertNil(try pending.publication(id))
            XCTAssertEqual(again.entry(id)?.title, "Only on this Mac")
        }

        func testOfflineWriteRestartAndInterruptedHydration() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let id = try files.create(drawing: XCTUnwrap(FolioSession()).drawing)
            _ = try await owner.publish(id, visibility: .invite)
            files.update(id, title: "Offline")
            service.offline = true
            do { try await owner.update(id); XCTFail() } catch ShareFailure.unavailable {}
            service.offline = false
            service.lost = "write"
            do { try await owner.update(id); XCTFail() } catch ShareFailure.unavailable {}
            let (_, resumed) = try service.open()
            try await resumed.update(id)
            XCTAssertEqual(service.revision, 2)
            XCTAssertNil(try resumed.publication(id)?.pendingWrite)
            let record = try XCTUnwrap(resumed.publication(id))
            let base = try resumed.snapshot(id)
            let head = FolioShareDocument(
                title: "Newest", drawing: base.drawing, assets: [:], objectIDs: base.objectIDs)
            service.body = try head.seal(id: record.id, revision: 3, key: record.key, previous: base)
            service.revision = 3
            // Reopen with the new document on disk and the journal still at revision two.
            service.failSaveAfter = 1
            do { try await resumed.update(id); XCTFail() } catch ManagedError.storage {}
            XCTAssertEqual(try resumed.snapshot(id), head)
            XCTAssertEqual(try resumed.publication(id)?.pendingInstall?.revision, 3)
            // The server reverted to the old title while the app was closed.
            service.revision = 4
            service.body = try base.seal(id: record.id, revision: 4, key: record.key, previous: head)
            let (_, restarted) = try service.open()
            try await restarted.update(id)
            XCTAssertEqual(try restarted.publication(id)?.revision, 4)
            XCTAssertEqual(try restarted.snapshot(id), base)
            XCTAssertEqual(service.requests.filter { $0 == "write" }.count, 1)
        }

        func testUnconfirmedWriteCannotUndoALocalRevert() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let id = try files.create(drawing: XCTUnwrap(FolioSession()).drawing)
            files.update(id, title: "Original")
            _ = try await owner.publish(id, visibility: .invite)
            service.failBeforeWrite = true
            files.update(id, title: "Unconfirmed")
            do { try await owner.update(id); XCTFail() } catch ShareFailure.unavailable {}
            files.update(id, title: "Original")
            service.failBeforeWrite = false
            service.delayed = nil
            try await owner.update(id)
            let committed = try await owner.download(id)
            XCTAssertEqual(committed.revision, 2)
            XCTAssertEqual(committed.document.title, "Original")
            XCTAssertNil(try owner.publication(id)?.pendingWrite)
        }

        func testLateWriteCannotReapplyUndoneTitleOverDrawingEdit() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let canvas = try XCTUnwrap(FolioSession())
            let id = try files.create(drawing: canvas.drawing)
            files.update(id, title: "Original")
            _ = try await owner.publish(id, visibility: .invite)
            files.update(id, title: "Undone")
            service.failBeforeWrite = true
            do { try await owner.update(id); XCTFail() } catch ShareFailure.unavailable {}
            canvas.send(FolioPasteText, text: "Keep this drawing")
            files.update(id, title: "Original", drawing: canvas.drawing)
            service.failBeforeWrite = false
            do { try await owner.update(id); XCTFail() } catch ShareFailure.conflict {}
            XCTAssertEqual(files.entry(id)?.title, "Original")
            XCTAssertEqual(files.entry(id)?.drawing, canvas.drawing)
            XCTAssertEqual(service.revision, 2)
        }

        func testInterruptedKeepBothUsesInstalledBaseAfterRestart() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let id = try files.create(drawing: XCTUnwrap(FolioSession()).drawing)
            _ = try await owner.publish(id, visibility: .invite)
            let record = try XCTUnwrap(owner.publication(id))
            let base = try owner.snapshot(id)
            let remote = FolioShareDocument(
                title: "Second", drawing: base.drawing, assets: [:], objectIDs: base.objectIDs)
            service.body = try remote.seal(id: record.id, revision: 2, key: record.key, previous: base)
            service.revision = 2
            files.update(id, title: "Local")
            service.failSaveAfter = 1
            do {
                _ = try await owner.keepBoth(id, publication: record.id, revision: 2)
                XCTFail()
            } catch ManagedError.storage {}
            XCTAssertEqual(try owner.snapshot(id), remote)
            service.body = try base.seal(id: record.id, revision: 3, key: record.key, previous: remote)
            service.revision = 3
            let (again, restarted) = try service.open()
            try await restarted.update(id)
            XCTAssertEqual(try restarted.snapshot(id), base)
            XCTAssertTrue(again.entries.contains { $0.title == "Local (Copy)" && $0.objectIDs == nil })
            XCTAssertFalse(service.requests.contains("write"))
        }

        func testConflictRecoveryChecksRevisionAndLocalEdits() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let canvas = try XCTUnwrap(FolioSession())
            canvas.send(FolioPasteText, text: "Both copies")
            let id = try files.create(drawing: canvas.drawing)
            _ = try await owner.publish(id, visibility: .invite)
            let record = try XCTUnwrap(owner.publication(id))
            let base = try owner.snapshot(id)
            let remote = FolioShareDocument(
                title: "Shared", drawing: base.drawing, assets: [:], objectIDs: base.objectIDs)
            service.body = try remote.seal(id: record.id, revision: 2, key: record.key, previous: base)
            service.revision = 2
            files.update(id, title: "Mine")
            do { try await owner.update(id); XCTFail() } catch ShareFailure.conflict {}
            func recover(_ revision: Int) async throws -> UUID {
                try await owner.keepBoth(id, publication: record.id, revision: revision)
            }
            do { _ = try await recover(3); XCTFail() } catch ShareFailure.conflict {}
            service.duringRead = { files.update(id, title: "Later edit") }
            do { _ = try await recover(2); XCTFail() } catch ShareFailure.conflict {}
            XCTAssertEqual(files.entries.count, 1)
            XCTAssertEqual(files.entry(id)?.title, "Later edit")
            let copy = try await recover(2)
            let (again, restarted) = try service.open()
            XCTAssertEqual(again.entry(copy)?.title, "Later edit (Copy)")
            XCTAssertNil(again.entry(copy)?.objectIDs)
            XCTAssertNil(try restarted.publication(copy))
            XCTAssertEqual(try restarted.snapshot(id), remote)
            XCTAssertEqual(try restarted.publication(id)?.revision, 2)
            XCTAssertFalse(service.requests.contains("write"))
        }

        func testMissingMediaAndUnsavedDrawingStayLocal() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let canvas = try XCTUnwrap(FolioSession())
            let id = try files.create(drawing: canvas.drawing)
            _ = try await owner.publish(id, visibility: .invite)
            canvas.applyMedia(
                .init(kind: .image, source: UUID().uuidString + ".png", name: "Image", width: 40, height: 40))
            files.update(id, drawing: canvas.drawing)
            XCTAssertThrowsError(try owner.snapshot(id)) { XCTAssertTrue($0 is ShareFailure) }
            do { try await owner.update(id); XCTFail() } catch ShareFailure.missingMedia {}
            let file = files.directory.appendingPathComponent(id.uuidString + ".folio")
            try Data("externally changed".utf8).write(to: file)
            files.update(id, title: "Unsaved")
            XCTAssertTrue(files.unsaved.contains(id))
            XCTAssertNil(owner.frame(id, canvas: canvas))
            do { try await owner.update(id); XCTFail() } catch ShareFailure.unavailable {}
            XCTAssertEqual(service.revision, 1)
            XCTAssertFalse(service.requests.contains("write"))
        }

        func testRecoveryPanelFitsInBothAppearances() async throws {
            let service = Service()
            defer { service.close() }
            let (files, owner) = try service.open()
            let id = try files.create(drawing: XCTUnwrap(FolioSession()).drawing)
            _ = try await owner.publish(id, visibility: .invite)
            let approvals = FolioApprovals()
            approvals.markPending()
            service.revision = 2
            approvals.update(try await owner.status(id))
            for state in ["conflict", "withdrawal"] {
                if state == "withdrawal" {
                    service.offline = true
                    do { try await owner.makePrivate(id); XCTFail() } catch ShareFailure.unavailable {}
                    approvals.update(nil)
                }
                for scheme in [ColorScheme.light, .dark] {
                    let panel = FolioSharePanel(
                        client: owner, id: id, title: "Design notes", publication: try owner.publication(id),
                        approvals: approvals
                    ).background(.background).environment(\.colorScheme, scheme)
                    let host = NSHostingView(rootView: panel)
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    host.frame = NSRect(origin: .zero, size: host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    for _ in 0..<50 where approvals.busy { try await Task.sleep(for: .milliseconds(10)) }
                    host.frame = NSRect(origin: .zero, size: host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertFalse(approvals.busy)
                    XCTAssertEqual(host.bounds.width, 344, accuracy: 1)
                    XCTAssertLessThan(host.bounds.height, 480)
                    if let path = ProcessInfo.processInfo.environment["FOLIO_SHARE_RENDER"] {
                        let file = URL(fileURLWithPath: path).appendingPathComponent("\(state)-\(scheme).png")
                        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        try bitmap.representation(using: .png, properties: [:])?.write(to: file)
                    }
                }
            }
        }

        func testClosingPresenceDropsQueuedMoves() async throws {
            final class Sink: FolioPresenceProvider {
                var posts = 0
                func post(_ sample: FolioPresence) async throws { posts += 1 }
            }
            let sink = Sink()
            let live = FolioLive(local: UUID(), canvas: try XCTUnwrap(FolioSession()), provider: sink)
            live.move(.zero)
            live.stop()
            live.move(CGPoint(x: 20, y: 50))
            await Task.yield()
            XCTAssertEqual(sink.posts, 0)
        }
    }
#endif
