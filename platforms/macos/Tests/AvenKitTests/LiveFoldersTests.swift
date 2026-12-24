import AvenCore
import Foundation
import XCTest
@testable import AvenKit

final class LiveFoldersTests: XCTestCase {
    @MainActor
    func testClosingLoadedOrSelectedLiveItemsDismissesThemButHonorsUnloadCancellation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let source = LiveFolderSource(service: .github)
        let space = store.space.id
        let folder = try XCTUnwrap(store.applyWorkspace { $0.configureLiveFolder(source, inSpace: space) })
        let items = (1...3).map {
            LiveFolderItem(
                key: String($0), url: URL(string: "https://github.com/a/b/pull/" + String($0))!,
                title: "Review " + String($0))
        }
        _ = store.applyWorkspace {
            $0.refreshLiveFolder(folder, inSpace: space, revision: source.revision, items: items, openTabs: [])
        }
        let first = try XCTUnwrap(store.space.tabs.first?.id)
        store.selectTab(first)
        let page = try XCTUnwrap(engine.page)
        page.allowsClose = false
        store.closeTab(first)
        XCTAssertNotNil(store.tab(first)?.liveItem)
        XCTAssertTrue(store.space.folders[0].live?.dismissedItems.isEmpty == true)
        page.allowsClose = true
        store.closeTab(first)
        XCTAssertNil(store.tab(first), "Closing an open managed pin removes it rather than only unloading it")
        store.closeSidebarTabs(store.space.tabs.map(\.id))
        XCTAssertTrue(store.space.tabs.isEmpty)
        XCTAssertEqual(Set(store.space.folders[0].live?.dismissedItems ?? []), Set(items.map(\.key)))
        _ = store.applyWorkspace {
            $0.refreshLiveFolder(folder, inSpace: space, revision: source.revision, items: items, openTabs: [])
        }
        XCTAssertTrue(store.space.tabs.isEmpty)
    }

    @MainActor
    func testRecentWebsiteRefreshDropsUnseenManagedPinsAndKeepsSelectedWorkOpen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var rows = [
            ["url": "https://github.com/a/b/pull/1", "title": "Active review", "detail": ""],
            ["url": "https://github.com/a/b/pull/2", "title": "Historical review", "detail": ""],
        ]
        let client = LiveFolders(
            store: store,
            sessionRead: { query, _ in
                XCTAssertTrue(
                    URLComponents(url: query.url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
                        $0.name == "q" && $0.value?.contains("updated:>=") == true
                    } == true)
                return try JSONDecoder().decode(
                    EssentialPageSnapshot.self,
                    from: JSONSerialization.data(withJSONObject: [
                        "url": query.url.absoluteString, "title": "Reviews", "signedIn": true, "signedOut": false,
                        "account": "github.com:fixture", "items": rows,
                    ]))
            })
        defer { client.stop() }
        var source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        source.includeAssigned = false; source.includeAuthored = false; source.includeMentions = false
        source.includeIssues = false
        try await client.configure(source, spaceID: store.space.id, secret: "", user: "")
        let folder = try XCTUnwrap(store.space.folders.first?.id)
        try await finish(client, folder: folder)
        XCTAssertNil(client.statuses[folder]?.error)
        let selected = try XCTUnwrap(store.space.tabs.first?.id)
        store.workspace.spaces[0].selectedTabID = selected
        rows = []
        client.refresh(folder, force: true)
        try await finish(client, folder: folder)
        XCTAssertNil(client.statuses[folder]?.error)
        XCTAssertEqual(store.space.tabs.map(\.id), [selected])
        XCTAssertNil(store.space.tabs[0].liveItem)
        XCTAssertFalse(store.space.tabs[0].pinned)
        XCTAssertEqual(store.space.selectedTabID, selected)
    }

    @MainActor
    func testWebsiteReviewFeedFollowsItsNextPageAndPublishesBothAsPins() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var visited: [URL] = []
        let client = LiveFolders(
            store: store,
            sessionRead: { query, owner in
                XCTAssertEqual(owner, store.space.profileID)
                visited.append(query.url)
                let parts = try XCTUnwrap(URLComponents(url: query.url, resolvingAgainstBaseURL: false))
                let second = parts.queryItems?.contains { $0.name == "p" && $0.value == "2" } == true
                var items: [[String: String]] = [
                    [
                        "url": "https://github.com/a/b/pull/\(second ? 2 : 1)",
                        "title": second ? "Second review" : "First review", "detail": "",
                    ]
                ]
                if !second {
                    var next = parts; next.queryItems?.append(.init(name: "p", value: "2"))
                    items.append(["url": try XCTUnwrap(next.url).absoluteString, "title": "Next", "detail": ""])
                }
                return try JSONDecoder().decode(
                    EssentialPageSnapshot.self,
                    from: JSONSerialization.data(withJSONObject: [
                        "url": query.url.absoluteString, "title": "Reviews", "signedIn": true, "signedOut": false,
                        "account": "github.com:fixture", "items": items,
                    ]))
            })
        defer { client.stop() }
        var source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        source.includeAssigned = false; source.includeAuthored = false; source.includeMentions = false
        source.includeIssues = false
        try await client.configure(source, spaceID: store.space.id, secret: "", user: "")
        let folder = try XCTUnwrap(store.space.folders.first?.id)
        try await finish(client, folder: folder)
        XCTAssertNil(client.statuses[folder]?.error)
        XCTAssertEqual(visited.count, 2)
        XCTAssertEqual(
            store.space.tabs.filter { $0.folderID == folder }.map(\.displayTitle), ["First review", "Second review"])
        XCTAssertTrue(store.space.tabs.allSatisfy(\.pinned))
    }

    @MainActor
    func testWebsiteFoldersUseOnlyTheirProfileSessionShareAcrossSpacesAndKeepUnseenPins() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let profile = store.space.profileID, original = store.space.id
        let shared = try XCTUnwrap(
            store.applyWorkspace { $0.addSpace(name: "Shared", profileID: profile, isPrivate: false) })
        let keys = TestLiveFolderKeys(), server = TestLiveFolderServer()
        var rows: [[String: Any]] = [["url": "https://github.com/a/b/pull/1", "title": "Review"]]
        var signedIn = true, profiles: [UUID] = [], account = "github.com:account-a"
        let client = LiveFolders(
            store: store, credentials: keys, fetch: { try await server.fetch($0) },
            sessionRead: { query, owner in
                profiles.append(owner)
                return try JSONDecoder().decode(
                    EssentialPageSnapshot.self,
                    from: JSONSerialization.data(withJSONObject: [
                        "url": query.url.absoluteString, "title": "Fixture", "signedIn": signedIn,
                        "signedOut": !signedIn, "items": rows.map { $0.merging(["detail": ""]) { old, _ in old } },
                        "account": account,
                    ]))
            })
        defer { client.stop() }
        var source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        source.activityPeriod = .allTime
        try await client.configure(source, spaceID: original, secret: "", user: "")
        let first = try XCTUnwrap(store.workspace.spaces.first { $0.id == original }?.folders.first)
        try await finish(client, folder: first.id)
        XCTAssertNil(client.statuses[first.id]?.error)
        let pins = store.space.tabs.filter { $0.folderID == first.id }
        XCTAssertEqual(pins.count, 1, "Matching personal feeds merge into a single ordinary pin")
        XCTAssertTrue(pins.allSatisfy(\.pinned))
        XCTAssertEqual(
            Set(pins[0].liveItem?.reasons ?? []), Set(["Review requested", "Assigned", "Created by you", "Mentioned"]))
        let owned = try XCTUnwrap(store.profilePreferences(profile).liveFolderSources.first)
        let second = try XCTUnwrap(store.applyWorkspace { $0.configureLiveFolder(owned, inSpace: shared) })
        rows = []
        client.refresh(first.id, force: true)
        try await finish(client, folder: first.id)
        XCTAssertEqual(store.workspace.spaces.first { $0.id == original }?.tabs.compactMap(\.liveItem).count, 1)
        rows = [["url": "https://github.com/a/b/pull/1", "title": "Closed", "closed": true]]
        client.refresh(second, force: true)
        try await finish(client, folder: second)
        XCTAssertTrue(store.workspace.spaces.first { $0.id == original }?.tabs.compactMap(\.liveItem).isEmpty == true)
        rows = [["url": "https://github.com/a/b/pull/2", "title": "Next"]]
        client.refresh(first.id, force: true)
        try await finish(client, folder: first.id)
        XCTAssertEqual(store.workspace.spaces.first { $0.id == shared }?.tabs.compactMap(\.liveItem).count, 1)
        let firstIdentity = try XCTUnwrap(store.profilePreferences(profile).liveFolderSources.first?.sessionIdentity)
        XCTAssertEqual(firstIdentity.count, 64)
        account = "github.com:account-b"
        rows = [["url": "https://github.com/a/b/pull/3", "title": "Other account"]]
        client.refresh(second, force: true)
        try await finish(client, folder: second)
        for space in store.workspace.spaces where space.profileID == profile {
            XCTAssertEqual(
                space.tabs.compactMap(\.liveItem).map(\.url.absoluteString), ["https://github.com/a/b/pull/3"],
                "A→B without an observed sign-out must not merge A’s missing work")
        }
        XCTAssertNotEqual(store.profilePreferences(profile).liveFolderSources.first?.sessionIdentity, firstIdentity)
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(store.workspace), as: UTF8.self).contains("github.com:account-"))
        signedIn = false
        client.refresh(first.id, force: true)
        try await finish(client, folder: first.id)
        for space in store.workspace.spaces where space.profileID == profile {
            XCTAssertTrue(space.tabs.compactMap(\.liveItem).isEmpty)
        }
        XCTAssertEqual(client.statuses[second]?.error, client.statuses[first.id]?.error)
        XCTAssertTrue(client.statuses[first.id]?.error?.contains("sign in") == true)
        XCTAssertEqual(Set(profiles), [profile])
        let credentialCalls = await keys.profiles, apiCalls = await server.count
        XCTAssertTrue(credentialCalls.isEmpty)
        XCTAssertEqual(apiCalls, 0)
    }

    @MainActor
    func testQueuedDiscoveryRechecksProfileOptOutBeforeReadingPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://github.com/a/b")))
        store.workspace.spaces[0].tabs = [tab]
        let page = TestPage(tab.id.uuidString)
        page.url = tab.url
        store.pages[tab.id] = page
        let client = LiveFolders(store: store)
        defer { client.stop() }

        // Change consent in the same main-actor turn, before the queued task can run.
        client.discoverAvailable()
        store.updateProfilePreferences(store.space.profileID) {
            var preferences = LiveFolderPreferences()
            preferences.automaticConnections = false
            $0.liveFolders = preferences
        }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(page.essentialExtractions, 0)

        store.updateProfilePreferences(store.space.profileID) { $0.liveFolders?.automaticConnections = true }
        client.discoverAvailable()
        for _ in 0..<100 where page.essentialExtractions == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(page.essentialExtractions, 1)
    }

    @MainActor
    func testAutomaticDiscoveryRequiresSignedInEvidenceAndHonorsProfileOptOut() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let tab = AvenTab(url: URL(string: "https://github.com/a/b?private-query=must-not-save")!)
        store.workspace.spaces[0].tabs = [tab]
        let page = TestPage(tab.id.uuidString); page.url = tab.url
        store.pages[tab.id] = page
        let client = LiveFolders(
            store: store,
            sessionRead: { query, _ in
                try JSONDecoder().decode(
                    EssentialPageSnapshot.self,
                    from: JSONSerialization.data(withJSONObject: [
                        "url": query.url.absoluteString, "title": "", "signedIn": true, "signedOut": false, "items": [],
                        "account": "github.com:discovery",
                    ]))
            })
        defer { client.stop() }
        func state(_ signedIn: Bool) throws -> String {
            String(
                decoding: try JSONSerialization.data(withJSONObject: [
                    "url": tab.url.absoluteString, "title": "", "signedIn": signedIn, "signedOut": false, "items": [],
                    "account": "github.com:discovery",
                ]), as: UTF8.self)
        }
        page.essentialSnapshot = try state(false)
        client.discoverAvailable()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(store.space.folders.isEmpty)
        store.updateProfilePreferences(store.space.profileID) {
            var preferences = LiveFolderPreferences(); preferences.automaticConnections = false;
            $0.liveFolders = preferences
        }
        page.essentialSnapshot = try state(true)
        let extractions = page.essentialExtractions
        client.discoverAvailable()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(page.essentialExtractions, extractions)
        store.updateProfilePreferences(store.space.profileID) { $0.liveFolders?.automaticConnections = true }
        page.postponeEssentialExtraction = true
        client.discoverAvailable()
        for _ in 0..<20 where page.essentialCallbacks.isEmpty { await Task.yield() }
        let late = try XCTUnwrap(page.essentialCallbacks.first)
        let originalProfile = store.space.profileID, other = AvenProfile(name: "Other")
        store.workspace.profiles.append(other)
        store.workspace.spaces[0].profileID = other.id
        client.cancelUnavailable()
        late(try state(true))
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(
            store.space.folders.isEmpty, "A delayed old-profile discovery must not configure the replacement profile")
        store.workspace.spaces[0].profileID = originalProfile
        page.postponeEssentialExtraction = false
        client.discoverAvailable()
        for _ in 0..<100 where store.space.folders.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let source = try XCTUnwrap(store.space.folders.first?.live)
        XCTAssertEqual(source.profileID, store.space.profileID)
        XCTAssertEqual(source.sessionURL?.absoluteString, "https://github.com")
        client.discoverAvailable()
        XCTAssertEqual(store.space.folders.count, 1)
    }

    @MainActor
    func testEditingAWebsiteConnectionUsesOnlyTheCurrentIdentityForThatSession() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let profile = store.space.profileID, space = store.space.id
        let client = LiveFolders(store: store, credentials: TestLiveFolderKeys())
        defer { client.stop() }
        let first = String(repeating: "a", count: 64), second = String(repeating: "b", count: 64)
        var source = LiveFolderSource(service: .gitlab, site: URL(string: "https://first.example.test"))
        source.sessionURL = source.site
        source.paused = true
        source.sessionIdentity = first
        _ = try XCTUnwrap(store.applyWorkspace { $0.configureLiveFolder(source, inSpace: space) })
        @MainActor func saved() throws -> LiveFolderSource {
            try XCTUnwrap(store.profilePreferences(profile).liveFolderSources.first)
        }
        @MainActor func observe(_ identity: String) throws {
            let current = try saved()
            XCTAssertTrue(
                store.applyWorkspace {
                    $0.publishLiveItems(
                        [], removed: [], identity: identity, source: current, profile: profile, open: [])
                })
        }

        var draft = try saved()
        draft.includeAuthored = false
        try observe(second)
        try await client.configure(draft, spaceID: space, secret: "", user: "")
        XCTAssertEqual(try saved().sessionIdentity, second)
        XCTAssertEqual(store.space.folders.first?.live?.sessionIdentity, second)
        XCTAssertFalse(try saved().includeAuthored)
        do {
            try await client.configure(draft, spaceID: space, secret: "", user: "")
            XCTFail("Accepted an outdated connection revision")
        } catch LiveFolderAPIError.invalid {}

        draft = try saved()
        XCTAssertTrue(store.applyWorkspace { $0.clearLiveAccount(draft, profile: profile, open: []) })
        try await client.configure(draft, spaceID: space, secret: "", user: "")
        XCTAssertNil(try saved().sessionIdentity)

        try observe(first)
        draft = try saved()
        draft.site = URL(string: "https://second.example.test")
        draft.sessionURL = draft.site
        try await client.configure(draft, spaceID: space, secret: "", user: "")
        XCTAssertNil(try saved().sessionIdentity)

        try observe(second)
        draft = try saved()
        draft.sessionURL = nil
        try await client.configure(draft, spaceID: space, secret: "fixture-token", user: "")
        XCTAssertNil(try saved().sessionIdentity)
        XCTAssertNil(store.space.folders.first?.live?.sessionIdentity)
    }

    @MainActor
    func testChangingAProfileConnectionsServerRequiresANewTokenBeforeAnyWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let keys = TestLiveFolderKeys(), server = TestLiveFolderServer()
        let client = LiveFolders(store: store, credentials: keys, fetch: { try await server.fetch($0) })
        defer { client.stop() }
        var source = LiveFolderSource(service: .gitlab, site: URL(string: "https://first.example.test"))
        source.paused = true
        try await client.configure(source, spaceID: store.space.id, secret: "original", user: "")
        var saved = try XCTUnwrap(store.profilePreferences(store.space.profileID).liveFolderSources.first)
        saved.site = URL(string: "https://second.example.test")
        do {
            try await client.configure(saved, spaceID: store.space.id, secret: "", user: "");
            XCTFail("Reused another server’s token")
        } catch LiveFolderAPIError.credentials {}
        let writes = await keys.profiles
        XCTAssertEqual(writes.count, 1)
        XCTAssertEqual(store.profilePreferences(store.space.profileID).liveFolderSources.first?.site, source.site)
        try await client.configure(saved, spaceID: store.space.id, secret: "replacement", user: "")
        XCTAssertEqual(store.profilePreferences(store.space.profileID).liveFolderSources.first?.site, saved.site)
    }

    @MainActor
    func testSharedProfileViewsUseOneProfileCredentialAndOneFetchAndNeverFeedAnotherProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let profile = store.space.profileID
        let shared = try XCTUnwrap(
            store.applyWorkspace { $0.addSpace(name: "Shared", profileID: profile, isPrivate: false) })
        let other = try XCTUnwrap(store.applyWorkspace { $0.addProfile(name: "Other", icon: nil, isPrivate: false) })
        let foreign = try XCTUnwrap(
            store.applyWorkspace { $0.addSpace(name: "Foreign", profileID: other.id, isPrivate: false) })
        var source = LiveFolderSource(service: .github)
        source.includeAuthored = false; source.includeMentions = false; source.includeReviews = false
        let first = try XCTUnwrap(store.applyWorkspace { $0.configureLiveFolder(source, inSpace: store.space.id) })
        let owned = try XCTUnwrap(store.profilePreferences(profile).liveFolderSources.first)
        let second = try XCTUnwrap(store.applyWorkspace { $0.configureLiveFolder(owned, inSpace: shared) })
        let keys = TestLiveFolderKeys(), server = TestLiveFolderServer()
        let client = LiveFolders(store: store, credentials: keys, fetch: { try await server.fetch($0) })
        defer { client.stop() }
        client.refresh(first, force: true)
        client.refresh(second, force: true)
        try await finish(client, folder: first)
        let profiles = await keys.profiles
        XCTAssertEqual(profiles, [profile])
        let count = await server.count
        XCTAssertEqual(count, 2, "One identity request and one assigned-work request serve both Spaces")
        XCTAssertEqual(store.workspace.spaces.first { $0.id == shared }?.tabs.count, 1)
        XCTAssertTrue(store.workspace.spaces.first { $0.id == foreign }?.tabs.isEmpty == true)
        do {
            try await client.configure(owned, spaceID: foreign, secret: "must-not-write", user: "");
            XCTFail("Foreign profile accepted")
        } catch LiveFolderAPIError.invalid {}
        let after = await keys.profiles
        XCTAssertEqual(after, [profile])
    }

    @MainActor
    func testNativeFeedDownloadAgainstTheLocalHTTPFixture() async throws {
        guard let address = ProcessInfo.processInfo.environment["AVEN_FEED_TEST_URL"], let url = URL(string: address)
        else { throw XCTSkip("Run with the local feed HTTP fixture") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let client = LiveFolders(
            store: store,
            fetch: { request in
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                return (data, response)
            })
        defer { client.stop() }
        var source = LiveFolderSource(service: .feeds)
        source.feeds = [url]
        try await client.configure(source, spaceID: store.space.id, secret: "", user: "")
        let folder = try XCTUnwrap(store.space.folders.first)
        try await finish(client, folder: folder.id)
        XCTAssertNil(client.statuses[folder.id]?.error)
        XCTAssertEqual(store.space.tabs.map(\.title), ["Aven fixture article"])
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testRefreshIsLazyAndFailureKeepsCachedPinsAndProfileScopedCredentials() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let keys = TestLiveFolderKeys(), server = TestLiveFolderServer()
        let client = LiveFolders(store: store, credentials: keys, fetch: { try await server.fetch($0) })
        defer { client.stop() }
        var source = LiveFolderSource(service: .github)
        source.includeAuthored = false; source.includeMentions = false; source.includeReviews = false
        try await client.configure(source, spaceID: store.space.id, secret: "fixture-token", user: "")
        let folder = try XCTUnwrap(store.space.folders.first)
        try await finish(client, folder: folder.id)
        XCTAssertEqual(store.space.tabs.count, 1)
        XCTAssertTrue(store.pages.isEmpty, "Refreshing a folder must not load its pins")
        let identity = store.space.tabs[0].id
        let profiles = await keys.profiles
        XCTAssertEqual(Set(profiles), [store.space.profileID])
        await server.fail()
        client.refresh(folder.id, force: true)
        try await finish(client, folder: folder.id)
        XCTAssertEqual(store.space.tabs.map(\.id), [identity])
        XCTAssertNotNil(client.statuses[folder.id]?.error)
        try store.workspace.validate()
    }

    @MainActor
    func testPauseAndGlobalSwitchKeepTheFolderAndStopAutomaticRequests() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let server = TestLiveFolderServer(), keys = TestLiveFolderKeys()
        let client = LiveFolders(store: store, credentials: keys, fetch: { try await server.fetch($0) })
        defer { client.stop() }
        var source = LiveFolderSource(service: .github)
        source.paused = true
        try await client.configure(source, spaceID: store.space.id, secret: "fixture-token", user: "")
        client.refreshDue()
        let count = await server.count
        XCTAssertEqual(count, 0)
        XCTAssertEqual(store.space.folders.count, 1)
        store.updatePreferences { $0.liveFolders.automaticRefresh = false }
        client.refreshDue()
        let after = await server.count
        XCTAssertEqual(after, 0)
        XCTAssertEqual(store.space.folders.first?.live?.service, .github)
    }

    @MainActor
    func testLockedSpacesNeverReadCredentialsOrRefresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(store.applyWorkspace { $0.configureLiveFolder(source, inSpace: store.space.id) })
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        let keys = TestLiveFolderKeys(), server = TestLiveFolderServer()
        let client = LiveFolders(store: store, credentials: keys, fetch: { try await server.fetch($0) })
        defer { client.stop() }
        client.refresh(folder, force: true)
        await Task.yield()
        let calls = await keys.profiles
        let count = await server.count
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(count, 0)
        XCTAssertNil(client.statuses[folder])
    }

    @MainActor
    private func finish(_ client: LiveFolders, folder: UUID) async throws {
        for _ in 0..<100 {
            if client.statuses[folder]?.refreshing != true { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The fixture refresh did not finish")
    }
}

private actor TestLiveFolderKeys: LiveFolderCredentialStorage {
    var profiles = [UUID]()
    func read(profile: UUID, source: LiveFolderSource) -> LiveFolderCredential {
        profiles.append(profile)
        return LiveFolderCredential(secret: "fixture-token")
    }
    func write(_ credential: LiveFolderCredential, profile: UUID, source: LiveFolderSource) { profiles.append(profile) }
    func remove(profile: UUID, source: LiveFolderSource) {}
}

private actor TestLiveFolderServer {
    var count = 0
    private var failing = false
    func fail() { failing = true }
    func fetch(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        count += 1
        if failing { throw LiveFolderAPIError.unavailable }
        let body =
            request.url?.path == "/user"
            ? "{\"login\":\"test\"}"
            : "{\"total_count\":1,\"incomplete_results\":false,\"items\":[{\"id\":1,\"title\":\"Review\",\"html_url\":\"https://github.com/test/project/pull/1\"}]}"
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { throw LiveFolderAPIError.invalid }
        return (Data(body.utf8), response)
    }
}
