import AvenCore
import Foundation
import XCTest
@testable import AvenKit

final class DynamicEssentialsTests: XCTestCase {
    @MainActor
    func testLiveMailSelectionUsesTheExistingPageAndRejectsStaleItems() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let inbox = URL(string: "https://mail.google.com/mail/u/1/#inbox")!
        var tab = AvenTab(url: inbox, pinned: true)
        tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let live = TestPage(tab.id.uuidString)
        live.url = inbox
        store.pages[tab.id] = live
        engine.deferred = true
        store.dynamicEssentials.refresh(tab.id)
        for _ in 0..<50 where engine.pending == nil { await Task.yield() }
        let reader = try XCTUnwrap(engine.page)
        reader.essentialSnapshot = """
            {"url":"https://mail.google.com/mail/u/1/#search/is:unread","title":"Inbox","signedOut":false,
             "items":[{"url":"https://mail.google.com/mail/u/1/?authuser=1#inbox/abc","title":"Mail","detail":""}]}
            """
        let callback = try XCTUnwrap(engine.pending)
        callback(reader, nil)
        for _ in 0..<80 where store.dynamicEssentials.previews[tab.id]?.refreshing == true {
            try await Task.sleep(for: .milliseconds(50))
        }
        let item = try XCTUnwrap(store.dynamicEssentials.previews[tab.id]?.items.first)
        XCTAssertTrue(live.essentialOpens.isEmpty)
        store.openEssentialItem(item, from: tab.id)
        XCTAssertEqual(live.essentialOpens.map(\.absoluteString), ["https://mail.google.com/mail/u/1/#inbox/abc"])
        XCTAssertTrue(store.selectedPage === live)
        XCTAssertEqual(store.space.tabs.count, 1)
        XCTAssertEqual(store.selectedTab?.pinnedURL, inbox)
        store.dynamicEssentials.stop()
        store.openEssentialItem(item, from: tab.id)
        XCTAssertEqual(live.essentialOpens.count, 1)
    }

    @MainActor
    func testRemovingThePendingSourceLetsItsRemainingPeerRetryWithoutWaitingForTheInterval() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var first = AvenTab(url: URL(string: "https://github.com/")!, pinned: true); first.essential = true
        var peer = first; peer.id = UUID()
        store.workspace.spaces[0].tabs = [first, peer]
        var pending: [UUID: CheckedContinuation<EssentialPageSnapshot, Error>] = [:]
        let client = DynamicEssentials(
            store: store,
            read: { _, id, _ in
                try await withCheckedThrowingContinuation { pending[id] = $0 }
            })
        defer {
            client.stop()
            for continuation in pending.values { continuation.resume(throwing: CancellationError()) }
        }
        client.refresh(first.id); client.refresh(peer.id)
        for _ in 0..<30 where pending[first.id] == nil { await Task.yield() }
        let source = try XCTUnwrap(client.source(for: first.id))
        store.workspace.spaces[0].tabs.removeFirst()
        client.reconcile()
        XCTAssertFalse(client.previews[peer.id]?.refreshing == true)
        client.refresh(peer.id)
        for _ in 0..<30 where pending[peer.id] == nil { await Task.yield() }
        XCTAssertNotNil(pending[peer.id])
        try XCTUnwrap(pending.removeValue(forKey: first.id)).resume(
            returning: snapshot(source: source, title: "Cancelled"))
        try XCTUnwrap(pending.removeValue(forKey: peer.id)).resume(
            returning: snapshot(source: source, title: "Remaining"))
        try await finish(client, tab: peer.id)
        XCTAssertNil(client.previews[first.id])
        XCTAssertEqual(client.previews[peer.id]?.items.first?.title, "Remaining")
    }

    @MainActor
    func testBackgroundPreloadIsBoundedAndSharesPendingReadsWithinTheProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var first = AvenTab(url: URL(string: "https://github.com/")!, pinned: true); first.essential = true
        var peer = first; peer.id = UUID()
        var second = first; second.id = UUID(); second.essentialPreview = .init()
        second.essentialPreview?.filter = .reviews
        var third = first; third.id = UUID(); third.essentialPreview = .init()
        third.essentialPreview?.filter = .assigned
        store.workspace.spaces[0].tabs = [first, peer, second, third]
        let saved = store.workspace
        var reads = 0
        var pending: [UUID: CheckedContinuation<EssentialPageSnapshot, Error>] = [:]
        let client = DynamicEssentials(
            store: store,
            read: { _, id, _ in
                reads += 1
                return try await withCheckedThrowingContinuation { pending[id] = $0 }
            })
        defer {
            client.stop()
            for continuation in pending.values { continuation.resume(throwing: CancellationError()) }
        }
        client.start()
        for _ in 0..<30 where pending.count < 2 { await Task.yield() }
        XCTAssertEqual(Set(pending.keys), [first.id, second.id])
        client.refresh(peer.id)
        client.refresh(first.id)
        XCTAssertEqual(reads, 2, "Hover joins the background request instead of opening another page")
        try XCTUnwrap(pending.removeValue(forKey: first.id)).resume(
            returning: snapshot(source: XCTUnwrap(client.source(for: first.id)), title: "Preloaded"))
        for _ in 0..<30 where pending[third.id] == nil { await Task.yield() }
        XCTAssertEqual(Set(pending.keys), [second.id, third.id])
        XCTAssertEqual(client.previews[peer.id]?.items.first?.title, "Preloaded")
        for id in [second.id, third.id] {
            try XCTUnwrap(pending.removeValue(forKey: id)).resume(
                returning: snapshot(source: XCTUnwrap(client.source(for: id)), title: "Preloaded"))
        }
        try await finish(client, tab: third.id)
        client.refreshDue()
        client.refresh(peer.id)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(store.workspace, saved)
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testDueRefreshKeepsCachedContentVisibleAndThrottlesRepeatedHoverAndFailures() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true); tab.essential = true
        var peer = tab; peer.id = UUID()
        store.workspace.spaces[0].tabs = [tab, peer]
        var clock = Date(timeIntervalSince1970: 1_000)
        var pending: CheckedContinuation<EssentialPageSnapshot, Error>?
        var reads = 0
        let client = DynamicEssentials(
            store: store, now: { clock },
            read: { source, _, _ in
                reads += 1
                if reads == 1 { return try self.snapshot(source: source, title: "Cached") }
                return try await withCheckedThrowingContinuation { pending = $0 }
            })
        defer { client.stop(); pending?.resume(throwing: CancellationError()) }
        client.refreshDue()
        try await finish(client, tab: tab.id)
        let checked = client.previews[tab.id]?.checked
        clock.addTimeInterval(299)
        client.refreshDue(); client.refresh(tab.id); client.refresh(peer.id)
        XCTAssertEqual(reads, 1)
        clock.addTimeInterval(1)
        client.refreshDue()
        for _ in 0..<30 where pending == nil { await Task.yield() }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(client.previews[tab.id]?.items.first?.title, "Cached")
        XCTAssertEqual(client.previews[peer.id]?.items.first?.title, "Cached")
        XCTAssertTrue(client.previews[peer.id]?.refreshing == true)
        pending?.resume(throwing: DynamicEssentials.Failure.unavailable); pending = nil
        try await finish(client, tab: tab.id)
        XCTAssertEqual(client.previews[peer.id]?.checked, checked)
        XCTAssertTrue(client.previews[peer.id]?.stale == true)
        XCTAssertFalse(client.previews[peer.id]?.refreshing == true)
        client.refreshDue(); client.refresh(tab.id); client.refresh(peer.id)
        XCTAssertEqual(reads, 2)
    }

    @MainActor
    func testBackgroundRefreshHonorsOptOutLocksAndMusicAndStopRejectsLateResults() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true); tab.essential = true
        var music = AvenTab(url: URL(string: "https://open.spotify.com/")!, pinned: true); music.essential = true
        store.workspace.spaces[0].tabs = [tab, music]
        var pending: CheckedContinuation<EssentialPageSnapshot, Error>?
        var reads = 0
        let client = DynamicEssentials(
            store: store,
            read: { _, _, _ in
                reads += 1
                return try await withCheckedThrowingContinuation { pending = $0 }
            })
        defer { client.stop(); pending?.resume(throwing: CancellationError()) }
        store.updateDynamicEssentialPreferences(inSpace: store.space.id) { $0.automaticRefresh = false }
        client.refreshDue()
        XCTAssertTrue(client.previews.isEmpty)
        store.updateDynamicEssentialPreferences(inSpace: store.space.id) { $0.automaticRefresh = true }
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        client.refreshDue()
        XCTAssertTrue(client.previews.isEmpty)
        store.workspace.spaces[0].protection = nil
        client.start()
        for _ in 0..<30 where pending == nil { await Task.yield() }
        XCTAssertEqual(reads, 1)
        XCTAssertNil(client.previews[music.id], "Preloading must never create a second music player")
        let source = try XCTUnwrap(client.source(for: tab.id))
        client.stop()
        pending?.resume(returning: try snapshot(source: source, title: "Too late")); pending = nil
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(client.previews.isEmpty)
        XCTAssertEqual(reads, 1)
    }

    @MainActor
    func testGitHubReviewPreviewReadsTheSameProfileWorkFeedWithoutOpeningThePR() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        var settings = EssentialPreviewSettings(); settings.filter = .reviews
        tab.essentialPreview = settings
        store.workspace.spaces[0].tabs = [tab]
        var connection = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: tab.url))
        connection.activityPeriod = .threeMonths
        _ = store.applyWorkspace { $0.configureLiveFolder(connection, inSpace: store.space.id) }
        engine.deferred = true
        let source = try XCTUnwrap(store.dynamicEssentials.source(for: tab.id))
        var expected = try XCTUnwrap(source.githubWorkSource)
        expected.activityPeriod = .threeMonths
        let query = try XCTUnwrap(LiveFolderWebsiteQuery.queries(for: expected).first)
        store.dynamicEssentials.refresh(tab.id)
        for _ in 0..<50 where engine.pending == nil { await Task.yield() }
        let page = try XCTUnwrap(engine.page), callback = try XCTUnwrap(engine.pending)
        page.essentialSnapshot = String(
            decoding: try JSONSerialization.data(withJSONObject: [
                "url": query.url.absoluteString, "title": "Reviews", "signedIn": true, "signedOut": false,
                "account": "github.com:fixture",
                "items": [
                    ["url": "https://github.com/a/b/pull/1", "title": "Review this", "detail": ""]
                ],
            ]), as: UTF8.self)
        callback(page, nil)
        for _ in 0..<250 where store.dynamicEssentials.previews[tab.id]?.refreshing == true {
            try await Task.sleep(for: .milliseconds(10))
        }
        let preview = try XCTUnwrap(store.dynamicEssentials.previews[tab.id])
        XCTAssertNil(preview.message)
        XCTAssertEqual(preview.items.map(\.title), ["Review this"])
        XCTAssertEqual(page.committedURL, query.url)
        XCTAssertEqual(engine.createdProfiles.last, store.space.profileID.uuidString)
        XCTAssertTrue(engine.closed.contains(page.identifier))
        XCTAssertFalse(page.visible)
    }

    @MainActor
    func testIdentityFailuresClearEverySharedPreviewAndCancelPeerReadsWithoutTouchingOtherProfiles() async throws {
        for failure in [DynamicEssentials.Failure.signedOut, .accountChanged] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
            let profile = store.space.profileID, other = AvenProfile(name: "Other")
            store.workspace.profiles.append(other)
            var first = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
            first.essential = true
            var peer = first; peer.id = UUID()
            var foreign = first; foreign.id = UUID()
            store.workspace.spaces[0].tabs = [first]
            var shared = AvenSpace(name: "Shared", profileID: profile); shared.tabs = [peer]
            var separate = AvenSpace(name: "Separate", profileID: other.id); separate.tabs = [foreign]
            store.workspace.spaces += [shared, separate]
            var rejecting = false, delaying = false, reads = 0
            var pending: CheckedContinuation<EssentialPageSnapshot, Error>?
            let client = DynamicEssentials(
                store: store,
                read: { source, tab, profile in
                    reads += 1
                    if rejecting && tab == first.id { throw failure }
                    if delaying && tab == peer.id {
                        return try await withCheckedThrowingContinuation { pending = $0 }
                    }
                    return try self.snapshot(source: source, title: profile.uuidString)
                })
            defer { client.stop(); pending?.resume(throwing: CancellationError()) }
            client.refresh(first.id)
            try await finish(client, tab: first.id)
            client.refresh(peer.id)
            client.refresh(foreign.id)
            try await finish(client, tab: foreign.id)
            let source = try XCTUnwrap(client.source(for: first.id))
            let oldItem = try XCTUnwrap(client.previews[peer.id]?.items.first)
            let foreignPreview = client.previews[foreign.id]
            delaying = true
            client.refresh(peer.id, force: true)
            for _ in 0..<20 where pending == nil { await Task.yield() }
            XCTAssertNotNil(pending)
            rejecting = true
            client.refresh(first.id, force: true)
            try await finish(client, tab: first.id)
            XCTAssertTrue(client.previews[first.id]?.items.isEmpty == true)
            XCTAssertEqual(client.previews[peer.id], client.previews[first.id])
            XCTAssertFalse(client.owns(oldItem, from: peer.id))
            XCTAssertEqual(client.previews[foreign.id], foreignPreview)
            pending?.resume(returning: try snapshot(source: source, title: "Old account")); pending = nil
            for _ in 0..<10 { await Task.yield() }
            let completedReads = reads
            client.refresh(first.id)
            client.refresh(peer.id)
            XCTAssertEqual(reads, completedReads)
            XCTAssertTrue(client.previews[peer.id]?.items.isEmpty == true)
            XCTAssertNil(client.previews[peer.id]?.checked)
            rejecting = false; delaying = false
            client.refresh(peer.id, force: true)
            try await finish(client, tab: peer.id)
            XCTAssertEqual(client.previews[first.id]?.items.first?.title, profile.uuidString)
        }
    }

    @MainActor
    func testLateResponseFromPreviousProfileCannotOverwriteTheNewProfileEvenWhenTransportIgnoresCancellation()
        async throws
    {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true); tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let first = store.space.profileID, second = AvenProfile(name: "Second")
        store.workspace.profiles.append(second)
        var pending: [UUID: CheckedContinuation<EssentialPageSnapshot, Error>] = [:]
        defer { for continuation in pending.values { continuation.resume(throwing: CancellationError()) } }
        let client = DynamicEssentials(
            store: store,
            read: { _, _, profile in
                try await withCheckedThrowingContinuation { pending[profile] = $0 }
            })
        defer { client.stop() }
        client.refresh(tab.id)
        for _ in 0..<20 where pending[first] == nil { await Task.yield() }
        let source = try XCTUnwrap(client.source(for: tab.id))
        store.workspace.spaces[0].profileID = second.id
        client.reconcile()
        client.refresh(tab.id)
        for _ in 0..<20 where pending[second.id] == nil { await Task.yield() }
        try XCTUnwrap(pending.removeValue(forKey: second.id)).resume(
            returning: snapshot(source: source, title: "Second profile"))
        try await finish(client, tab: tab.id)
        try XCTUnwrap(pending.removeValue(forKey: first)).resume(
            returning: snapshot(source: source, title: "Old profile"))
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(client.previews[tab.id]?.items.first?.title, "Second profile")
    }

    @MainActor
    func testPreviewSettingsBelongToTheSpaceAndUseItsCurrentProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let profile = store.space.profileID
        let other = AvenProfile(name: "Other")
        store.workspace.profiles.append(other)
        var first = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        first.essential = true
        var second = first; second.id = UUID()
        var foreign = first; foreign.id = UUID()
        store.workspace.spaces[0].tabs = [first]
        var shared = AvenSpace(name: "Shared", profileID: profile); shared.tabs = [second]
        var different = AvenSpace(name: "Different", profileID: other.id); different.tabs = [foreign]
        store.workspace.spaces += [shared, different]
        var settings = EssentialPreviewSettings(); settings.enabled = false
        store.updateEssentialPreview(first.id, settings: settings)
        XCTAssertTrue(store.essentialPreviewSettings(for: second.id).enabled)
        XCTAssertTrue(store.essentialPreviewSettings(for: foreign.id).enabled)
        var reads: [UUID] = []
        let client = DynamicEssentials(
            store: store,
            read: { source, _, profile in
                reads.append(profile)
                return try self.snapshot(source: source, title: profile.uuidString)
            })
        defer { client.stop() }
        client.refresh(first.id)
        client.refresh(second.id)
        client.refresh(foreign.id)
        try await finish(client, tab: foreign.id)
        XCTAssertEqual(Set(reads), [profile, other.id])
        XCTAssertEqual(client.previews[foreign.id]?.items.first?.title, other.id.uuidString)
        settings.enabled = true
        store.updateEssentialPreview(first.id, settings: settings)
        client.refresh(first.id)
        try await finish(client, tab: first.id)
        client.refresh(second.id)
        try await finish(client, tab: second.id)
        XCTAssertEqual(reads.count, 2, "Matching previews can still reuse the same profile and source cache")
        XCTAssertEqual(client.previews[second.id]?.items.first?.title, profile.uuidString)
        let ownItem = try XCTUnwrap(client.previews[first.id]?.items.first)
        XCTAssertTrue(client.owns(ownItem, from: first.id))
        XCTAssertTrue(client.owns(ownItem, from: second.id))
        XCTAssertFalse(client.owns(ownItem, from: foreign.id))
        store.workspace.spaces[0].tabs[0].profileID = other.id
        XCTAssertTrue(client.owns(ownItem, from: first.id), "A tab binding must not change the Space’s preview account")
        XCTAssertEqual(store.dynamicEssentialProfile(for: first.id), profile)
        store.workspace.spaces[0].profileID = other.id
        XCTAssertFalse(client.owns(ownItem, from: first.id), "A Space profile change revokes the previous account")
        client.reconcile()
        client.refresh(first.id)
        try await finish(client, tab: first.id)
        XCTAssertEqual(client.previews[first.id]?.items.first?.title, other.id.uuidString)
        var music = AvenTab(url: URL(string: "https://open.spotify.com/")!, pinned: true)
        music.essential = true
        music.profileID = profile
        store.workspace.spaces[0].tabs.append(music)
        XCTAssertNil(client.source(for: music.id), "Music must not read a player signed into another profile")
        store.workspace.spaces[0].tabs[1].profileID = nil
        XCTAssertNotNil(client.source(for: music.id))
    }

    @MainActor
    func testSpacePreferencesStayIndependentAndLockedSpacesRejectEdits() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let first = store.space.id
        let second = AvenSpace(name: "Second", profileID: store.space.profileID)
        store.workspace.spaces.append(second)
        store.updateDynamicEssentialPreferences(inSpace: first) {
            $0.enabled = false; $0.badges = true; $0.refreshMinutes = 15; $0.disabledServices = [.gmail]
        }
        XCTAssertFalse(store.dynamicEssentialPreferences(inSpace: first).enabled)
        XCTAssertTrue(store.dynamicEssentialPreferences(inSpace: second.id).enabled)
        XCTAssertEqual(store.dynamicEssentialPreferences(inSpace: second.id).disabledServices, [])
        let saved = store.workspace.spaces[0].dynamicEssentials
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        store.updateDynamicEssentialPreferences(inSpace: first) { $0.enabled = true }
        XCTAssertEqual(store.workspace.spaces[0].dynamicEssentials, saved)
        XCTAssertNil(store.presentationWorkspace.spaces[0].dynamicEssentials)
    }

    @MainActor
    func testFailedRefreshRetainsTheSuccessfulTimestampAndMarksCachedItemsStale() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        var fail = false
        let client = DynamicEssentials(
            store: store,
            read: { source, _, _ in
                if fail { throw DynamicEssentials.Failure.unavailable }
                return try self.snapshot(source: source, title: "Saved review")
            })
        defer { client.stop() }
        client.refresh(tab.id)
        try await finish(client, tab: tab.id)
        let checked = try XCTUnwrap(client.previews[tab.id]?.checked)
        fail = true
        client.refresh(tab.id, force: true)
        try await finish(client, tab: tab.id)
        XCTAssertEqual(client.previews[tab.id]?.checked, checked)
        XCTAssertEqual(client.previews[tab.id]?.items.first?.title, "Saved review")
        XCTAssertTrue(client.previews[tab.id]?.stale == true)
        XCTAssertTrue(client.previews[tab.id]?.message?.contains("saved preview") == true)
        fail = false
        client.refresh(tab.id, force: true)
        try await finish(client, tab: tab.id)
        XCTAssertFalse(client.previews[tab.id]?.stale == true)
        XCTAssertNil(client.previews[tab.id]?.message)
    }

    @MainActor
    func testLazyProfileScopedRefreshPreservesTheWorkspaceAndDoesNotPersistPreviewContents() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let saved = store.workspace
        var reads: [UUID] = []
        let client = DynamicEssentials(
            store: store,
            read: { source, _, profile in
                reads.append(profile)
                return try self.snapshot(source: source, title: "Session-only private fixture")
            })
        defer { client.stop() }
        XCTAssertTrue(client.previews.isEmpty)
        XCTAssertTrue(reads.isEmpty)
        client.refresh(tab.id)
        client.refresh(tab.id)
        try await finish(client, tab: tab.id)
        XCTAssertEqual(reads, [store.space.profileID])
        XCTAssertEqual(client.previews[tab.id]?.items.first?.title, "Session-only private fixture")
        XCTAssertEqual(store.workspace, saved)
        let encoded = try JSONEncoder().encode(store.workspace)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("Session-only private fixture"))
        client.refresh(tab.id)
        XCTAssertEqual(reads.count, 1)
        store.updateDynamicEssentialPreferences(inSpace: store.space.id) { $0.enabled = false }
        client.reconcile()
        XCTAssertTrue(client.previews.isEmpty)
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testRemovedReassignedAndLockedEssentialsCannotPublishLateResults() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let client = DynamicEssentials(
            store: store,
            read: { source, _, _ in
                try await Task.sleep(for: .milliseconds(80))
                return try self.snapshot(source: source, title: "Must be discarded")
            })
        defer { client.stop() }
        client.refresh(tab.id)
        await Task.yield()
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        client.reconcile()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(client.previews.isEmpty)
        XCTAssertNil(client.source(for: tab.id))
    }

    @MainActor
    func testWrongAccountAndSignedOutPagesNeverReplaceThePreviewWithTheirData() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let client = DynamicEssentials(
            store: store,
            read: { source, _, _ in
                try self.snapshot(source: source, title: "Wrong account", address: "https://github.com.evil.test/")
            })
        defer { client.stop() }
        client.refresh(tab.id)
        try await finish(client, tab: tab.id)
        XCTAssertTrue(client.previews[tab.id]?.items.isEmpty == true)
        XCTAssertTrue(client.previews[tab.id]?.message?.contains("account") == true)
    }

    @MainActor
    private func snapshot(source: EssentialSource, title: String, address: String? = nil) throws
        -> EssentialPageSnapshot
    {
        let payload: [String: Any] = [
            "url": address ?? source.requestURL.absoluteString, "title": "Fixture", "signedOut": false,
            "items": [
                ["url": "https://github.com/example/project/pull/1", "title": title, "detail": "Review requested"]
            ],
        ]
        return try JSONDecoder().decode(
            EssentialPageSnapshot.self, from: JSONSerialization.data(withJSONObject: payload))
    }
    @MainActor
    private func finish(_ client: DynamicEssentials, tab: UUID) async throws {
        for _ in 0..<100 where client.previews[tab]?.refreshing == true { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(client.previews[tab]?.refreshing == true)
    }
}
