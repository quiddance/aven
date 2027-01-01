#if AVEN_FOLIO_SHARING && DEBUG
    import AvenCore
    import AvenKit
    import CryptoKit
    import CAvenFolio
    import SwiftUI
    import XCTest
    @testable import AvenUI

    @MainActor
    final class FolioSharingTests: XCTestCase {
        func testConfirmedGrantReleasesControlsAndRejectsAnOlderRefresh() async throws {
            let approvals = FolioApprovals()
            let invite = FolioSharing.Invite(
                signer: "guest", recipient: "browser", digest: "first",
                expires: Int(Date().timeIntervalSince1970) + 60, editor: false)
            let previous = FolioSharing.Status(
                revision: 1, allowsEditors: false, publicEdit: false, pending: [invite], grants: [])
            approvals.update(previous)
            approvals.beginAction()
            XCTAssertTrue(approvals.busy)
            XCTAssertEqual(approvals.requests, [invite])
            approvals.granted(invite)
            let applied = try await approvals.refreshAfterConfirmation {
                XCTAssertFalse(approvals.busy)
                XCTAssertTrue(approvals.requests.isEmpty)
                approvals.beginAction()
                return previous
            }
            XCTAssertFalse(applied)
            XCTAssertTrue(approvals.needsAccessRefresh)
            XCTAssertTrue(approvals.busy)
            XCTAssertTrue(approvals.requests.isEmpty)
            XCTAssertEqual(approvals.status?.grants.map(\.signer), ["guest"])
            do {
                _ = try await approvals.refreshAfterConfirmation { throw ShareFailure.unavailable }
                XCTFail("Expected a failed list refresh")
            } catch ShareFailure.unavailable {}
            XCTAssertFalse(approvals.busy)
            XCTAssertTrue(approvals.needsAccessRefresh)
            XCTAssertTrue(approvals.requests.isEmpty)
            XCTAssertEqual(approvals.status?.grants.count, 1)
            approvals.update(approvals.status)
            XCTAssertFalse(approvals.needsAccessRefresh)
        }

        func testClaimChecksAccelerateForNewInvitationsAndBackOff() {
            let approvals = FolioApprovals()
            let now = Date()
            let expires = Int(now.timeIntervalSince1970) + 60
            let invite = FolioSharing.Invite(
                signer: nil, recipient: nil, digest: "waiting", expires: expires, editor: false)
            let value = FolioSharing.Status(
                revision: 1, allowsEditors: false, publicEdit: false, pending: [invite], grants: [])
            approvals.update(value, now: now)
            XCTAssertEqual(approvals.delayUntilCheck(now: now), 0.5)
            approvals.beginAction()
            XCTAssertGreaterThan(approvals.delayUntilCheck(now: now.addingTimeInterval(1)), 0)
            approvals.endAction()
            approvals.update(value, now: now.addingTimeInterval(31))
            XCTAssertEqual(approvals.delayUntilCheck(now: now.addingTimeInterval(33)), 1)
            XCTAssertEqual(approvals.delayUntilCheck(now: now.addingTimeInterval(34)), 0)
            approvals.update(value, now: now.addingTimeInterval(61))
            XCTAssertGreaterThan(approvals.delayUntilCheck(now: now.addingTimeInterval(65)), 0)
        }

        func testNotificationWakesOnlyAccessibleOwnerAndRechecksSignedStatus() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let library = FolioLibrary(workspace: root.appendingPathComponent("workspace.json")) { !$0.isEmpty }
            let key = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(file: root.appendingPathComponent("sealed"), key: { _ in key })
            let approvals = FolioApprovals()
            var accessible = true
            var checks = 0
            var duringCheck: (() throws -> Void)?
            let client = FolioSharing(
                library: library, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                accessible: { accessible }
            ) { operation, _ in
                if operation == "status" {
                    checks += 1
                    try duringCheck?()
                    return Data(
                        #"""
                        {"revision":1,"allowsEditors":false,"publicEdit":false,"grants":[],
                         "pending":[{"digest":"a","expires":4102444800,"editor":false,"signer":"guest","recipient":"key"}]}
                        """#.utf8)
                }
                return Data(#"{"revision":1,"ok":true}"#.utf8)
            }
            let session = try XCTUnwrap(FolioSession())
            let local = try library.create(drawing: session.drawing)
            _ = try await client.publish(local, visibility: .invite)
            let publication = try XCTUnwrap(client.publication(local)).id
            func notify() { approvals.claimsChanged(client, id: local, publication: publication) }

            approvals.update(.init(revision: 1, allowsEditors: false, publicEdit: false, pending: [], grants: []))
            approvals.claimsChanged(client, id: local, publication: "previous")
            accessible = false
            notify()
            XCTAssertNil(approvals.claimHint)
            XCTAssertGreaterThan(approvals.delayUntilCheck(), 0)

            accessible = true
            approvals.beginAction()
            notify()
            XCTAssertGreaterThan(approvals.delayUntilCheck(), 0)
            XCTAssertLessThanOrEqual(approvals.delayUntilCheck(), 0.05)
            _ = await approvals.checkIfDue(client, id: local)
            XCTAssertEqual(checks, 0)
            approvals.endAction()
            XCTAssertEqual(approvals.delayUntilCheck(), 0)
            XCTAssertTrue(approvals.requests.isEmpty)

            // A second claim during a check requires another read, even at the same revision.
            duringCheck = notify
            _ = await approvals.checkIfDue(client, id: local)
            XCTAssertEqual(checks, 1)
            XCTAssertTrue(approvals.requests.isEmpty)
            XCTAssertEqual(approvals.delayUntilCheck(), 0)
            duringCheck = nil
            _ = await approvals.checkIfDue(client, id: local)
            _ = await approvals.checkIfDue(client, id: local)
            XCTAssertEqual(checks, 2)
            XCTAssertEqual(approvals.requests.map { $0.digest }, ["a"])
            XCTAssertEqual(approvals.status?.grants.count, 0)
            XCTAssertNil(approvals.claimHint)

            notify()
            duringCheck = { throw ShareFailure.unavailable }
            _ = await approvals.checkIfDue(client, id: local)
            XCTAssertTrue(approvals.needsAccessRefresh)
            XCTAssertNil(approvals.claimHint)
            XCTAssertGreaterThan(approvals.delayUntilCheck(), 0)
            notify()
            approvals.update(nil)
            XCTAssertNil(approvals.claimHint)
            XCTAssertTrue(approvals.requests.isEmpty)

            notify()
            duringCheck = { accessible = false }
            _ = await approvals.checkIfDue(client, id: local)
            XCTAssertNil(approvals.status)
        }

        func testConcurrentInvitesUseIndependentLinksAndRequests() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let library = FolioLibrary(workspace: root.appendingPathComponent("workspace.json")) { !$0.isEmpty }
            let key = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(file: root.appendingPathComponent("sealed"), key: { _ in key })
            var digests = Set<String>()
            let client = FolioSharing(
                library: library, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                accessible: { true }
            ) { operation, body in
                if operation == "invite" {
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                    digests.insert(try XCTUnwrap(fields["digest"] as? String))
                    await Task.yield()
                }
                return Data(#"{"revision":1,"ok":true}"#.utf8)
            }
            let session = try XCTUnwrap(FolioSession())
            let local = try library.create(drawing: session.drawing)
            _ = try await client.publish(local, visibility: .invite)
            let first = Task { try await client.invite(local, editor: false) }
            let second = try await client.invite(local, editor: false)
            let link = try await first.value
            XCTAssertNotEqual(link, second)
            XCTAssertEqual(digests.count, 2)
        }

        func testRefreshUsesLatestAccessibleClientForQueuedEdits() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let library = FolioLibrary(workspace: root.appendingPathComponent("workspace.json")) { !$0.isEmpty }
            let key = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(file: root.appendingPathComponent("sealed"), key: { _ in key })
            let base = try XCTUnwrap(URL(string: "https://example.test"))
            let old = FolioSharing(library: library, base: base, vault: vault, accessible: { false }) { _, _ in
                XCTFail("Inactive workspace was used")
                throw ShareFailure.unavailable
            }
            var revision = 0
            var body = ""
            let current = FolioSharing(library: library, base: base, vault: vault, accessible: { true }) { op, data in
                if op == "publish" || op == "write" {
                    let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    body = try XCTUnwrap(request["body"] as? String)
                    revision += 1
                }
                return try JSONSerialization.data(withJSONObject: ["revision": revision, "body": body])
            }
            let session = try XCTUnwrap(FolioSession())
            let local = try library.create(drawing: session.drawing)
            _ = try await current.publish(local, visibility: .invite)
            let approvals = FolioApprovals()
            library.update(local, title: "First")
            approvals.schedule(old, id: local)
            library.update(local, title: "Second")
            approvals.schedule(current, id: local)
            for _ in 0..<100 where approvals.lastSent == 0 { try await Task.sleep(for: .milliseconds(25)) }
            XCTAssertEqual(approvals.lastSent, 1)
            XCTAssertEqual(revision, 2)
        }

        func testScopeRetiresWhileReplacingSpacesBeforeUpdatingSelection() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let profile = store.selectedProfileID
            let scope = SnapshotSessions.Scope(directory: root, space: store.space.id, profile: profile)
            _ = store.snapshotSessions.connection(for: scope) { { _, data in data } }
            XCTAssertTrue(store.snapshotSessions.isActive)
            let replacement = AvenSpace(name: "Replacement", profileID: profile)
            store.workspace.spaces = [replacement]
            XCTAssertFalse(store.snapshotSessions.isActive)
            store.workspace.selectedSpaceID = replacement.id
            XCTAssertEqual(store.space.id, replacement.id)
        }

        func testPreviewKeepsAccountSettingsExcluded() {
            XCTAssertEqual(managedProvider.availability, .excluded)
            XCTAssertNil(BrowserModules.accountTitle)
            #if AVEN_FOLIO_DISTRIBUTION
                XCTAssertEqual(try TesseraProvider.managedRoot().lastPathComponent, "Managed")
                XCTAssertEqual(FolioEndpoints.live?.scheme, "https")
                XCTAssertEqual(FolioEndpoints.viewer?.scheme, "https")
                XCTAssertEqual(FolioEndpoints.live, FolioEndpoints.viewer)
            #else
                XCTAssertEqual(try TesseraProvider.managedRoot().lastPathComponent, "ManagedFolioPreview")
            #endif
        }

        func testExplicitShareOnlyAndLocalVault() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let secret = SymmetricKey(size: .bits256)
            var requests = [String]()
            var accessible = true
            let vault = FolioShareVault(file: root.appendingPathComponent("sealed"), key: { _ in secret })
            let client = FolioSharing(
                library: library, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                accessible: { accessible }
            ) { _, data in
                let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let op = try XCTUnwrap(request["op"] as? String)
                requests.append(op)
                XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("unrelated"))
                if op == "publish" { XCTAssertNil(request["publicKey"]) }
                return Data(#"{"revision":1,"ok":true}"#.utf8)
            }
            let session = try XCTUnwrap(FolioSession())
            let local = try library.create(drawing: session.drawing)
            library.update(local, title: "Private title")
            XCTAssertNil(library.entry(local)?.objectIDs)
            let media = library.mediaDirectory(local)
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
            try Data("unrelated".utf8).write(to: media.appendingPathComponent("orphan.jpg"))
            XCTAssertTrue(try client.snapshot(local).assets.isEmpty)
            XCTAssertTrue(requests.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: vault.file.path))
            accessible = false
            do { _ = try await client.publish(local, visibility: .invite); XCTFail() } catch ShareFailure.unavailable {}
            XCTAssertTrue(requests.isEmpty)
            accessible = true
            let url = try await client.publish(local, visibility: .invite)
            let record = try XCTUnwrap(vault.load().documents[local])
            XCTAssertEqual(url.lastPathComponent, record.id)
            XCTAssertNotNil(library.entry(local)?.objectIDs)
            XCTAssertEqual(url.path, "/view/" + record.id)
            XCTAssertNil(try Data(contentsOf: vault.file).range(of: record.key))
            let document = try client.snapshot(local)
            let body = try document.seal(id: record.id, revision: 1, key: record.key)
            XCTAssertEqual(try FolioShareDocument.open(body, id: record.id, revision: 1, key: record.key), document)
            XCTAssertThrowsError(try FolioShareDocument.open(body, id: record.id, revision: 2, key: record.key))
            let invite = try await client.invite(local, editor: false)
            XCTAssertNil(invite.query)
            XCTAssertTrue(invite.fragment?.hasPrefix("invite=") == true)
            let duplicate = try library.duplicate(local)
            XCTAssertNil(try client.publication(duplicate))
            XCTAssertNil(library.entry(duplicate)?.objectIDs)
            accessible = false
            try store.trashFolio(local)
            XCTAssertThrowsError(
                try library.deletePermanently(local, generation: library.generation(local)) {
                    try client.publication(local) != nil
                })
            accessible = true
            XCTAssertEqual(try client.publication(local)?.id, record.id)
            XCTAssertThrowsError(
                try library.deletePermanently(local, generation: library.generation(local)) {
                    try client.publication(local) != nil
                })
            try library.restore(local)
            XCTAssertEqual(requests, ["publish", "invite"])
            try await client.makePrivate(local)
            XCTAssertEqual(requests, ["publish", "invite", "unshare"])
            XCTAssertTrue(try vault.load().documents.isEmpty)
            XCTAssertEqual(library.entry(local)?.title, "Private title")
        }

        func testLiveUpdateRecoversLostReplyAndStopsWhenPrivate() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let secret = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(file: root.appendingPathComponent("sealed"), key: { _ in secret })
            let local = try library.create(drawing: XCTUnwrap(FolioSession()).drawing)
            let monitor = FolioApprovals.monitor(for: library.directory, id: local)
            var revision = 0
            var body = ""
            var requests = [String]()
            let client = FolioSharing(
                library: library, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                accessible: { true }
            ) { op, data in
                requests.append(op)
                let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                if op == "publish" || op == "write" {
                    revision += 1
                    body = try XCTUnwrap(request["body"] as? String)
                    if revision == 2 { throw ShareFailure.unavailable }
                }
                return try JSONSerialization.data(withJSONObject: ["revision": revision, "body": body])
            }
            _ = try await client.publish(local, visibility: .invite)
            library.update(local, title: "One")
            do { try await client.update(local); XCTFail() } catch ShareFailure.unavailable {}
            library.update(local, title: "Two")
            try await client.update(local)
            XCTAssertEqual(try client.publication(local)?.revision, 3)
            XCTAssertNil(try client.publication(local)?.pendingWrite)
            library.update(local, title: "Stay local")
            monitor.schedule(client, id: local)
            try await client.makePrivate(local)
            try await Task.sleep(for: .milliseconds(650))
            XCTAssertEqual(requests, ["publish", "read", "write", "read", "write", "unshare"])
            XCTAssertFalse(monitor.syncFailed)
        }

        func testRestartRebasesOfflineEditsAndRejectsOverlappingText() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let first = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { first.shutdown() }
            let library = try XCTUnwrap(first.folios)
            let secret = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(file: library.directory.appendingPathComponent("sealed"), key: { _ in secret })
            let canvas = try XCTUnwrap(FolioSession())
            canvas.send(FolioPasteText, text: "Initial")
            let id = try library.create(drawing: canvas.drawing)
            var revision = 0
            var wire = ""
            var receipt = ""
            func open(_ store: FolioLibrary) throws -> FolioSharing {
                FolioSharing(
                    library: store, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                    accessible: { true }
                ) { op, data in
                    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    if op == "write" || op == "publish" {
                        wire = try XCTUnwrap(fields["body"] as? String)
                        revision += 1
                        if revision == 4 {
                            receipt = Data(SHA256.hash(data: Data(wire.utf8))).folioToken
                            throw ShareFailure.unavailable
                        }
                    } else if op == "receipt" {
                        XCTAssertEqual(fields["revision"] as? Int, 4)
                        return try JSONSerialization.data(withJSONObject: ["digest": receipt])
                    }
                    return try JSONSerialization.data(withJSONObject: ["body": wire, "revision": revision])
                }
            }
            let client = try open(library)
            _ = try await client.publish(id, visibility: .invite)
            let doc = try XCTUnwrap(client.publication(id))
            let base = try client.snapshot(id)
            func changed(_ title: String, _ previous: FolioShareDocument) throws -> FolioShareDocument {
                var map = try FolioCheckpoint.checkpoint(previous)
                let key = try XCTUnwrap((map["notes"] as? [String: String])?.keys.first)
                map["notes"] = [key: title]
                return try FolioCheckpoint.materialize(map)
            }
            library.update(id, title: "Offline title")
            let incoming = try changed("Guest", base)
            revision = 2
            wire = try incoming.seal(id: doc.id, revision: revision, key: doc.key, previous: base)
            let restart = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { restart.shutdown() }
            let reopened = try XCTUnwrap(restart.folios)
            reopened.load()
            let second = try open(reopened)
            try await second.update(id)
            XCTAssertEqual(revision, 3)
            let merged = try second.snapshot(id)
            XCTAssertEqual(merged.title, "Offline title")
            XCTAssertEqual(merged.drawing, incoming.drawing)
            let committed = try await second.download(id)
            XCTAssertEqual(committed.document, merged)
            // Lose the response for 4. Another writer advances from 4 to 5
            // before we reconnect. Preserve 5 and our subsequent offline edit.
            reopened.update(id, title: "Unacknowledged")
            do { try await second.update(id); XCTFail() } catch ShareFailure.unavailable {}
            let fourth = try second.snapshot(id)
            reopened.update(id, title: "Newer offline title")
            revision = 5
            wire = try changed("Fifth", fourth).seal(id: doc.id, revision: revision, key: doc.key, previous: fourth)
            try await second.update(id)
            let sixth = try second.snapshot(id)
            XCTAssertEqual(sixth.title, "Newer offline title")
            XCTAssertEqual(sixth.drawing, try changed("Fifth", fourth).drawing)
            XCTAssertEqual(revision, 6)
            XCTAssertNil(try second.publication(id)?.pendingWrite)
            let own = try changed("Local", sixth)
            reopened.update(id, drawing: own.drawing)
            revision = 7
            wire = try changed("Concurrent", sixth).seal(
                id: doc.id, revision: revision, key: doc.key, previous: sixth)
            do { try await second.update(id); XCTFail() } catch ShareFailure.conflict {}
            XCTAssertEqual(revision, 7)
            XCTAssertEqual(try second.snapshot(id), own)
            XCTAssertEqual(try second.publication(id)?.revision, 6)
        }

        func testApprovalPanelFitsAfterClaim() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = AvenStore(
                engine: nil, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let key = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(file: root.appendingPathComponent("sealed"), key: { _ in key })
            let client = FolioSharing(
                library: library, base: try XCTUnwrap(URL(string: "https://example.test")), vault: vault,
                accessible: { true }
            ) { op, _ in
                if op == "status" {
                    return Data(
                        #"{"revision":1,"allowsEditors":false,"publicEdit":false,"pending":[],"grants":[]}"#.utf8)
                }
                return Data(#"{"revision":1,"ok":true}"#.utf8)
            }
            let local = try library.create(drawing: XCTUnwrap(FolioSession()).drawing)
            _ = try await client.publish(local, visibility: .invite)
            let record = try XCTUnwrap(client.publication(local))
            let approvals = FolioApprovals()
            let view = FolioSharePanel(
                client: client, id: local, title: "A shared Folio", publication: record, approvals: approvals
            ).background(.background)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            await Task.yield()
            let initial = host.fittingSize.height
            let pending = FolioSharing.Invite(
                signer: "guest", recipient: "browser", digest: "claim",
                expires: Int(Date().timeIntervalSince1970) + 60, editor: false)
            let expired = FolioSharing.Invite(
                signer: "old", recipient: "browser", digest: "expired", expires: 1, editor: false)
            approvals.update(
                .init(revision: 1, allowsEditors: false, publicEdit: false, pending: [expired, pending], grants: []))
            XCTAssertEqual(approvals.requests, [pending])
            await Task.yield()
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, 344, accuracy: 1)
            XCTAssertGreaterThan(host.bounds.height, initial + 120)
            XCTAssertLessThan(host.bounds.height, 520)
            if let path = ProcessInfo.processInfo.environment["FOLIO_SHARE_RENDER"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: path + "/approval-host.png"))
            }
        }

        func testChangeSetAndStableIDs() throws {
            let raw = Data(
                #"{"version":3,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[0,50],"size":[112,138]},{"id":22,"origin":[90,50],"size":[112,138]}],"connectors":[{"id":99,"start":{"rect":7,"side":"right"},"end":{"rect":22,"side":"left"}}]},"groups":[{"members":[7,22],"angle":0}],"notes":{"7":"Hello","22":"World"}}"#
                    .utf8)
            let drawing = try XCTUnwrap(FolioSession(raw)).drawing
            let ids = FolioObjectIDs().reconciled(with: drawing)
            let empty = try XCTUnwrap(FolioSession()).drawing
            let reused = ids.reconciled(with: empty).reconciled(with: drawing)
            XCTAssertNotEqual(ids.keys["7"], reused.keys["7"])
            XCTAssertEqual(ids.keys.count, 4)
            let original = FolioShareDocument(title: "Test", drawing: drawing, assets: [:], objectIDs: ids)
            let actor = UUID()
            let bytes = try FolioCheckpoint.encode(original, revision: 1, actor: actor, previous: nil)
            let restored = try FolioCheckpoint.decode(bytes, revision: 1)
            XCTAssertThrowsError(try FolioCheckpoint.decode(bytes, revision: 2))
            XCTAssertEqual(try original.fingerprint(), try restored.fingerprint())
            let changed = FolioShareDocument(
                title: "New", drawing: restored.drawing, assets: [:], objectIDs: restored.objectIDs)
            let next = try FolioCheckpoint.encode(changed, revision: 2, actor: actor, previous: original)
            let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: next) as? [String: Any])
            let delta = try XCTUnwrap(wire["change"] as? [String: Any])
            XCTAssertEqual(delta["ops"] as? [[String]], [["set", "title"]])
            XCTAssertEqual(delta["base"] as? Int, 1)
            XCTAssertEqual(delta["actor"] as? String, actor.uuidString)
            let removed = FolioShareDocument(title: "New", drawing: empty, assets: [:], objectIDs: .init())
            let last = try FolioCheckpoint.encode(removed, revision: 3, actor: actor, previous: changed)
            let changes = try XCTUnwrap(
                (JSONSerialization.jsonObject(with: last) as? [String: Any])?["change"] as? [String: Any])
            let ops = try XCTUnwrap(changes["ops"] as? [[String]])
            XCTAssertTrue(ops.contains(["delete", "rectangles", try XCTUnwrap(ids.keys["7"])]))
        }

        func testShareChoicesFit() throws {
            for scheme in [ColorScheme.light, .dark] {
                let view = FolioShareChoices { _, _ in }.frame(width: 312).padding(16).background(.background)
                    .environment(\.colorScheme, scheme)
                let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
                XCTAssertEqual(image.width, 344)
                XCTAssertLessThan(image.height, 370)
                if let path = ProcessInfo.processInfo.environment["FOLIO_SHARE_RENDER"] {
                    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(
                        to: URL(fileURLWithPath: path + "/share-\(scheme).png"))
                }
            }
        }

        // The preview integration harness owns this disposable directory. Identity
        // operations run under a synthetic Custos store and never use the login keychain.
        func testNativeBrowserExchange() async throws {
            guard let path = ProcessInfo.processInfo.environment["AVEN_FOLIO_INTEROP"] else {
                throw XCTSkip("Run the cross-client lab")
            }
            let dir = URL(fileURLWithPath: path, isDirectory: true)
            func send(_ name: String, _ data: Data) throws {
                try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            }
            func receive(_ name: String) async throws -> Data {
                let url = dir.appendingPathComponent(name)
                for _ in 0..<600 {
                    if FileManager.default.fileExists(atPath: url.path) { return try Data(contentsOf: url) }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw ShareFailure.unavailable
            }
            let store = AvenStore(
                engine: nil, stateURL: dir.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let vaultKey = SymmetricKey(size: .bits256)
            let vault = FolioShareVault(
                file: library.directory.appendingPathComponent(FolioLibrary.sharingJournal), key: { _ in vaultKey })
            var index = 0
            var dropReply: String?
            let transport = WorkspaceSnapshots(
                base: try XCTUnwrap(URL(string: ProcessInfo.processInfo.environment["AVEN_FOLIO_ORIGIN"] ?? "")),
                vault: vault,
                accessible: { true }
            ) { operation, request in
                index += 1
                try send("request-\(index)", request)
                let reply = try await receive("response-\(index)")
                if operation == dropReply {
                    dropReply = nil
                    throw ShareFailure.unavailable
                }
                return reply
            }
            if ProcessInfo.processInfo.environment["AVEN_COLLECTION_INTEROP"] == "1" {
                let client = CollectionSnapshots(transport: transport)
                var source = AvenSpace(name: "Field notes", profileID: UUID())
                let folder = AvenFolder(name: "Reading")
                var guide = AvenTab(
                    url: try XCTUnwrap(URL(string: "https://guide.test/")), title: "Trail guide", pinned: true)
                guide.folderID = folder.id
                var map = AvenTab(url: try XCTUnwrap(URL(string: "https://map.test/")), title: "Map", pinned: true)
                map.folderID = folder.id
                let weather = AvenTab(url: try XCTUnwrap(URL(string: "https://weather.test/")), title: "Forecast")
                source.folders = [folder]
                source.tabs = [guide, map, weather]
                source.splits = [AvenSplit(tabIDs: [map.id, weather.id], layout: .sideBySide, anchor: map.id)]
                let doc = try XCTUnwrap(LinkCollection(space: source, scope: .space, isPrivate: false)).document
                dropReply = "publish"
                do {
                    _ = try await client.publishCollection(doc) { true }
                    XCTFail("Expected lost reply")
                } catch ShareFailure.unavailable {}
                XCTAssertFalse(FileManager.default.fileExists(atPath: vault.file.path))
                let pending = try XCTUnwrap(client.receipts().first)
                XCTAssertEqual(pending.state, .publishing)
                let otherOrigin = try XCTUnwrap(URL(string: "https://viewer.test"))
                XCTAssertTrue(try vault.receipts(at: otherOrigin).isEmpty)
                let url = try await client.publishCollection(doc) { true }
                XCTAssertEqual(url.lastPathComponent, pending.id)
                let again = try await client.publishCollection(doc) { true }
                XCTAssertEqual(again, url)
                try send("collection-url", Data(url.absoluteString.utf8))
                let guestFile = dir.appendingPathComponent("guest.json")
                let saved: UUID
                let reader: CollectionSnapshots
                do {
                    let guest = AvenStore(engine: nil, stateURL: guestFile, monitorDownloadFiles: false)
                    defer { guest.shutdown() }
                    let guestProfile = guest.space.profileID
                    _ = try XCTUnwrap(guest.folios)
                    let guestTransport = WorkspaceSnapshots(
                        base: client.collectionOrigin,
                        vault: FolioShareVault(file: dir.appendingPathComponent("guest-vault")) { _ in
                            XCTFail("A recipient must not need an owner key")
                            throw ShareFailure.unavailable
                        }, accessible: { true }
                    ) { _, _ in
                        XCTFail("Import must use the public reader")
                        throw ShareFailure.unavailable
                    }
                    reader = CollectionSnapshots(transport: guestTransport)
                    let received = try await reader.readCollection(url)
                    XCTAssertEqual(received, doc)
                    XCTAssertTrue(guest.importCollection(received, into: guest.space.id))
                    saved = guest.space.id
                    XCTAssertEqual(guest.space.profileID, guestProfile)
                    XCTAssertNil(store.linkCollection(in: saved, scope: .space))
                }
                _ = try await receive("collection-read")
                dropReply = "unshare"
                do {
                    try await client.revokeCollection(pending.id)
                    XCTFail("Expected lost reply")
                } catch ShareFailure.unavailable {}
                XCTAssertEqual(try client.receipts().first?.state, .withdrawing)
                try await client.revokeCollection(pending.id)
                XCTAssertTrue(try client.receipts().isEmpty)
                try send("collection-removed", Data())
                _ = try await receive("collection-closed")
                let unavailable = try? await reader.readCollection(url)
                XCTAssertNil(unavailable)
                let restored = AvenStore(engine: nil, stateURL: guestFile, monitorDownloadFiles: false)
                defer { restored.shutdown() }
                XCTAssertEqual(restored.linkCollection(in: saved, scope: .space)?.document, doc)
                let replacement = try await client.publishCollection(doc) { true }
                XCTAssertNotEqual(replacement, url)
                try await client.revokeCollection(replacement.lastPathComponent)
            }
            let client = FolioSharing(library: library, transport: transport)
            let canvas = try XCTUnwrap(FolioSession())
            canvas.send(FolioPasteText, text: "A shared paragraph")
            XCTAssertEqual(canvas.status.count, 1)
            let drawing = canvas.drawing
            let local = try library.create(drawing: drawing)
            library.update(local, title: "From Aven")
            _ = try await client.publish(local, visibility: .invite)
            let reopened = AvenStore(
                engine: nil, stateURL: dir.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { reopened.shutdown() }
            reopened.folios?.load()
            XCTAssertEqual(reopened.folios?.entry(local)?.objectIDs, library.entry(local)?.objectIDs)
            let invite = try await client.invite(local, editor: false)
            let approvals = FolioApprovals.monitor(for: library.directory, id: local)
            XCTAssertTrue(approvals === FolioApprovals.monitor(for: library.directory, id: local))
            approvals.update(try await client.status(local))
            XCTAssertEqual(approvals.status?.pending.count, 1)
            XCTAssertTrue(approvals.requests.isEmpty)
            let watcher = Task { await approvals.watch(client, id: local) }
            defer { watcher.cancel() }
            try send("link", Data(invite.absoluteString.utf8))
            let code = String(decoding: try await receive("code"), as: UTF8.self)
            for _ in 0..<200 where approvals.requests.isEmpty {
                try await Task.sleep(for: .milliseconds(50))
            }
            watcher.cancel()
            await watcher.value
            XCTAssertEqual(approvals.requests.count, 1)
            let publication = try XCTUnwrap(client.publication(local))
            let pending = try XCTUnwrap(approvals.requests.first)
            let contact = try XCTUnwrap(pending.contact)
            XCTAssertEqual(code, contact.code(for: publication.id, digest: pending.digest))
            let symbols = String(decoding: try await receive("symbols"), as: UTF8.self)
            XCTAssertEqual(symbols, contact.symbols(for: publication.id, digest: pending.digest))
            XCTAssertEqual(publication.visitorName(pending), "Mango")
            try await client.approve(local, invite: pending, remember: true)
            XCTAssertEqual(try client.contacts().values.first?.label, "Mango")
            XCTAssertEqual(try client.publication(local)?.visitorNames?[contact.signer], "Mango")
            approvals.update(try await client.status(local))
            XCTAssertTrue(approvals.requests.isEmpty)
            XCTAssertEqual(approvals.status?.grants.count, 1)
            try send("approved", Data())
            _ = try await receive("viewed")
            let observer = FolioLive(local: local, canvas: canvas)
            let watching = Task { await observer.observe(client, monitor: approvals) }
            defer { watching.cancel() }
            // Let the initial owner reconciliation finish before scheduling edits.
            for _ in 0..<100 where !observer.previewReady { try await Task.sleep(for: .milliseconds(30)) }
            XCTAssertTrue(observer.previewReady)
            let download = try await client.download(local)
            XCTAssertEqual(download.document.title, "From Aven")
            let restored = try XCTUnwrap(FolioSession(download.document.drawing))
            XCTAssertEqual(restored.status.count, 1)
            XCTAssertEqual(download.document.objectIDs, library.entry(local)?.objectIDs)
            XCTAssertTrue(String(decoding: download.document.drawing, as: UTF8.self).contains("A shared paragraph"))
            XCTAssertEqual(download.revision, 1)
            let saved = AvenStore(
                engine: nil, stateURL: dir.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { saved.shutdown() }
            let disk = try XCTUnwrap(saved.folios)
            disk.load()
            XCTAssertEqual(disk.entry(local)?.title, "From Aven")
            XCTAssertEqual(disk.entry(local)?.drawing, restored.drawing)
            XCTAssertEqual(library.entry(local)?.title, "From Aven")
            library.update(local, title: "Typing")
            approvals.schedule(client, id: local)
            restored.send(FolioPasteText, text: "Arrived live")
            library.update(local, title: "Owner revision", drawing: restored.drawing)
            approvals.schedule(client, id: local)
            let position = try JSONDecoder().decode([Double].self, from: await receive("live"))
            observer.move(CGPoint(x: position[0], y: position[1]))
            _ = try await receive("cursorSeen")
            observer.move(nil)
            _ = try await receive("cursorGone")
            for _ in 0..<100 where approvals.lastSent == 0 { try await Task.sleep(for: .milliseconds(30)) }
            XCTAssertEqual(approvals.lastSent, 1)
            try await client.update(local)
            let updated = try await client.download(local)
            XCTAssertEqual(updated.revision, 2)
            watching.cancel()
            await watching.value
            let stream = FolioLive(local: local, canvas: restored)
            restored.live = stream
            restored.save = { library.update(local, drawing: $0) }
            let observing = Task { await stream.observe(client, monitor: approvals) }
            defer { observing.cancel() }
            for _ in 0..<100 where !stream.previewReady { try await Task.sleep(for: .milliseconds(30)) }
            XCTAssertTrue(stream.previewReady)
            let original = restored.drawing
            try send("inkStart", Data(String(Date().timeIntervalSince1970 * 1000).utf8))
            restored.send(FolioPen, at: CGPoint(x: 250, y: 175))
            restored.send(FolioMove, at: CGPoint(x: 400, y: 180))
            _ = try await receive("inkOne")
            restored.send(FolioMove, at: CGPoint(x: 465, y: 215))
            _ = try await receive("inkTwo")
            XCTAssertEqual(restored.drawing, original)
            restored.send(FolioCancel)
            _ = try await receive("cancelled")
            XCTAssertTrue(restored.send(FolioSelect, at: CGPoint(x: 424, y: 324), scale: 0))
            restored.send(FolioMove, at: CGPoint(x: 514, y: 284))
            let moving = try XCTUnwrap(restored.displayedDrawing())
            XCTAssertNotEqual(moving, original)
            _ = try await receive("moved")
            XCTAssertEqual(restored.drawing, original)
            restored.send(FolioCancel)
            _ = try await receive("moveCancelled")
            restored.send(FolioText, text: "Before checkpoint")
            XCTAssertNotEqual(restored.drawing, original)
            _ = try await receive("earlyText")
            restored.send(FolioUndo)
            _ = try await receive("undone")
            XCTAssertEqual(restored.drawing, original)
            let durable = try await client.download(local)
            XCTAssertEqual(durable.revision, 2)
            XCTAssertEqual(durable.document.drawing, original)
            let media = try XCTUnwrap(FolioSession(drawing))
            let source = UUID().uuidString + ".png"
            media.applyMedia(.init(kind: .image, source: source, name: "Large image", width: 40, height: 40))
            let second = try library.create(drawing: media.drawing)
            let folder = library.mediaDirectory(second)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var png = try XCTUnwrap(
                Data(
                    base64Encoded:
                        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
            png.append(Data(repeating: 17, count: 7 * 1024 * 1024))
            try png.write(to: folder.appendingPathComponent(source))
            library.update(second, title: "Second document")
            _ = try await client.publish(second, visibility: .invite)
            #if AVEN_FOLIO_FILES
                let (portable, missing) = try await FolioArchive.export(
                    title: "Offline", drawing: media.drawing, directory: folder, format: .folio)
                XCTAssertEqual(missing, 0)
                let archive = dir.appendingPathComponent("Offline.folio")
                try portable.write(to: archive)
                let unpacked = try await FolioArchive.load(archive)
                XCTAssertEqual(unpacked.media[source], png)
            #endif
            let anonymous = try await client.invite(second, editor: false)
            try send("anonymous", Data(anonymous.absoluteString.utf8))
            observing.cancel()
            await observing.value
            _ = try await receive("waiting")
            let visitorStatus = try await client.status(second)
            let visitor = try XCTUnwrap(visitorStatus.pending.first)
            XCTAssertNotNil(visitor.contact)
            XCTAssertNil(visitor.nameBox)
            try await client.cancel(second, digest: visitor.digest)
            _ = try await receive("closed")
            let link = try await client.inviteAgain(
                second, contactID: XCTUnwrap(client.contacts().keys.first), editor: false)
            try send("again", Data(link.absoluteString.utf8))
            _ = try await receive("recognized")
            try await client.revoke(local, signer: contact.signer)
            library.update(local, title: "After revocation")
            dropReply = "write"
            do { try await client.update(local); XCTFail() } catch ShareFailure.unavailable {}
            XCTAssertNotNil(try client.publication(local)?.pendingWrite)
            try await client.update(local)
            XCTAssertEqual(try client.publication(local)?.revision, 3)
            XCTAssertNil(try client.publication(local)?.pendingWrite)
            try send("revoked", Data())
            _ = try await receive("accessClosed")
            try await client.makePrivate(second)
            let publicURL = try await client.publish(second, visibility: .publicRead)
            try send("public", Data(publicURL.absoluteString.utf8))
            _ = try await receive("viewing")
            library.update(second, title: "Public revision")
            let publicMonitor = FolioApprovals.monitor(for: library.directory, id: second)
            publicMonitor.schedule(client, id: second)
            _ = try await receive("publicLive")
            try await client.makePrivate(second)
            dropReply = "unshare"
            do { try await client.makePrivate(local); XCTFail() } catch ShareFailure.unavailable {}
            XCTAssertEqual(try client.publication(local)?.withdrawalPending, true)
            try await client.makePrivate(local)
            XCTAssertNil(try client.publication(local))
            try send("finished", Data())
        }
    }
#endif
