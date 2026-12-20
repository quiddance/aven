import XCTest
@testable import AvenKit

final class CommandBarTests: XCTestCase {
    @MainActor
    func testSplitNavigationStillQueuesUntilTheProtectedSpaceUnlocks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/original")
        store.workspace.spaces[0].protection = .init(method: .password, storageVersion: 2)
        XCTAssertTrue(store.isSpaceLocked(store.space.id))
        XCTAssertFalse(store.canAddSplit)
        let before = store.workspace
        store.navigate("https://example.test/queued", addingSplit: true)
        let url = try XCTUnwrap(URL(string: "https://example.test/other"))
        store.openTab(url, profileID: nil, addingSplit: true)
        XCTAssertEqual(store.workspace, before)
        XCTAssertEqual(
            store.pendingProtectedNavigation.map(\.input), ["https://example.test/queued", url.absoluteString])
        XCTAssertTrue(store.pendingProtectedNavigation.allSatisfy(\.addingSplit))
    }

    @MainActor
    func testViewSourceUsesTheLiveFrameInsteadOfRefetchingItsURL() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com/submitted")
        let original = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(engine.page)
        store.performCommand(.viewSource)
        XCTAssertEqual(page.actions, [.viewSource])
        XCTAssertEqual(store.space.tabs.map(\.id), [original.id])
        XCTAssertEqual(store.selectedTab?.url, original.url)
    }

    @MainActor
    func testRetainedClosedTabsSearchTitlesAndURLsWithoutMixingProfilesOrRepeatingURLs() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        let space = store.space.id
        let older = AvenTab(url: URL(string: "https://docs.example/guide")!, title: "Old guide")
        var newer = older
        newer.customTitle = "Documentation"
        let separate = AvenTab(url: URL(string: "https://private.example/docs")!, title: "Private guide")
        store.workspace.archivedTabs = [
            ArchivedTab(tab: older, spaceID: space, profileID: profile),
            ArchivedTab(tab: separate, spaceID: space, profileID: UUID()),
            ArchivedTab(tab: newer, spaceID: space, profileID: profile),
        ]
        XCTAssertEqual(store.commandBarClosedTabs(matching: " docs.example "), [newer])
        XCTAssertEqual(store.commandBarClosedTabs(matching: "documentation"), [newer])
        XCTAssertEqual(store.commandBarClosedTabs(matching: "guide"), [newer])
        XCTAssertTrue(store.commandBarClosedTabs(matching: "private").isEmpty)
    }

    func testSearchSuggestionsAcceptGoogleGuardWithoutAcceptingArbitraryPrefixes() {
        let response = Data(")]}'\n[\"aven\",[\"aven browser\",\"aven browser\",\"aven mac\"],[],{}]".utf8)
        XCTAssertEqual(SearchSuggestions.parse(response), ["aven browser", "aven mac"])
        XCTAssertTrue(SearchSuggestions.parse(Data("<html>[\"a\",[\"b\"]]".utf8)).isEmpty)
        XCTAssertTrue(SearchSuggestions.parse(Data(")]}'\nnot JSON".utf8)).isEmpty)
        XCTAssertTrue(SearchSuggestions.parse(Data(repeating: 32, count: 1_048_577)).isEmpty)
    }

    func testHistoryMatchesRejectUnsafeRowsAndUseAnAddressWhenTheTitleIsMissing() throws {
        let row: [String: Any] = ["url": "https://example.com/read", "visited": 1234.0]
        let match = try XCTUnwrap(HistoryMatch(snapshot: row))
        XCTAssertEqual(match.displayTitle, "example.com")
        XCTAssertEqual(match.visitedAt, Date(timeIntervalSince1970: 1234))
        for address in ["javascript:alert(1)", "spotify://song", "https://user:pass@example.com", "https:///", "/read"]
        {
            var invalid = row
            invalid["url"] = address
            XCTAssertNil(HistoryMatch(snapshot: invalid), address)
        }
        for visited in [Double.nan, Double.infinity, -1] {
            var invalid = row
            invalid["visited"] = visited
            XCTAssertNil(HistoryMatch(snapshot: invalid))
        }
    }

    @MainActor
    func testHistoryRequestsUseTheCurrentProfileAndReportFailures() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        engine.historyResults = [["url": "https://example.com/past", "title": "Past page", "visited": 1234.0]]
        let firstProfile = store.space.profileID
        let matches = try await store.commandBarHistory(matching: " past ")
        XCTAssertEqual(matches.map(\.title), ["Past page"])
        XCTAssertEqual(engine.historyQueries.last?.0, "past")
        XCTAssertEqual(engine.historyQueries.last?.1, firstProfile.uuidString)
        store.addProfile(name: "Separate", assigningTo: store.space.id)
        _ = try await store.commandBarHistory(matching: "past")
        XCTAssertNotEqual(store.space.profileID, firstProfile)
        XCTAssertEqual(engine.historyQueries.last?.1, store.space.profileID.uuidString)
        engine.historyFailure = "Unavailable"
        do {
            _ = try await store.commandBarHistory(matching: "past")
            XCTFail("A history failure was presented as an empty result")
        } catch { XCTAssertEqual(error.localizedDescription, "Unavailable") }
    }

    func testProviderTemplateEncodesTheWholeQueryAndRejectsUnsafeDestinations() throws {
        let provider = try XCTUnwrap(
            SearchProvider(name: " YouTube ", queryURL: "https://www.youtube.com/results?search_query=%s&source=aven"))
        XCTAssertEqual(provider.name, "YouTube")
        let query = "cats & dogs / #? 日本 + 100%"
        let url = try XCTUnwrap(provider.url(for: query))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(
            items, [URLQueryItem(name: "search_query", value: query), URLQueryItem(name: "source", value: "aven")])
        XCTAssertEqual(provider.faviconURL?.absoluteString, "https://www.youtube.com/favicon.ico")
        XCTAssertNil(provider.url(for: "  \n"))
        let path = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://example.com/search/{query}"))
        XCTAssertEqual(path.url(for: "a/b")?.absoluteString, "https://example.com/search/a%2Fb")
        for invalid in [
            "javascript:alert('{query}')", "file:///tmp/{query}", "https://example.com/search",
            "https://{query}.example.com/", "https://example.com:{query}/", "https://user:pass@example.com/?q={query}",
            "https:///?q={query}", "https:example.com/?q={query}",
        ] {
            XCTAssertNil(SearchProvider(name: "Unsafe", queryURL: invalid), invalid)
        }
        XCTAssertNil(SearchProvider(name: "  ", queryURL: provider.queryURL))
    }

    func testProvidersRoundTripAndOlderProfilesKeepTheirDefaults() throws {
        let old = try JSONDecoder().decode(ProfilePreferences.self, from: Data("{\"searchEngine\":\"Brave\"}".utf8))
        XCTAssertTrue(old.searchProviders.isEmpty)
        XCTAssertEqual(old.searchEngine, .brave)
        var preferences = old
        preferences.searchProviders = [
            try XCTUnwrap(SearchProvider(name: "Video", queryURL: "https://example.com/?q={query}"))
        ]
        XCTAssertEqual(
            try JSONDecoder().decode(ProfilePreferences.self, from: JSONEncoder().encode(preferences)), preferences)
        let legacy = try JSONEncoder().encode(preferences)
        let saved = String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "Brave", with: "Bing")
        let migrated = try JSONDecoder().decode(ProfilePreferences.self, from: Data(saved.utf8))
        XCTAssertEqual(migrated.searchEngine, .duckDuckGo)
        XCTAssertEqual(migrated.searchProviders, preferences.searchProviders)
    }

    func testRecentTabsAndSearchStayInTheCurrentSpaceAndSwitchWithoutDuplicating() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("workspace.json")
            let store = AvenStore(engine: nil, stateURL: path)
            defer { store.shutdown() }
            let profileID = store.space.profileID
            var tabs = (0..<8).map { index in
                var tab = AvenTab(url: URL(string: "https://example.com/\(index)")!, title: "Match \(index)")
                tab.lastVisitedAt = Date(timeIntervalSince1970: Double(index))
                return tab
            }
            tabs[7].customTitle = "Custom name"
            tabs[6].lastVisitedAt = tabs[7].lastVisitedAt
            store.workspace.spaces[0].tabs = tabs
            store.addSpace(name: "Other", profileID: profileID)
            store.navigate("https://other.example/Match")
            store.selectSpace(store.workspace.spaces[0].id)
            XCTAssertEqual(store.commandBarTabs(matching: "").map(\.id), [6, 7, 5, 4, 3].map { tabs[$0].id })
            XCTAssertEqual(store.commandBarTabs(matching: " MATCH ").count, 8)
            XCTAssertEqual(store.commandBarTabs(matching: "Custom").map(\.id), [tabs[7].id])
            XCTAssertEqual(store.commandBarTabs(matching: "/2").map(\.id), [tabs[2].id])
            XCTAssertTrue(store.commandBarTabs(matching: "other.example").isEmpty)
            store.showCommandBar()
            store.selectTab(store.commandBarTabs(matching: "")[0].id)
            XCTAssertEqual(store.selectedTab?.id, tabs[6].id)
            XCTAssertEqual(store.commandBarTabs(matching: "").map(\.id), [7, 5, 4, 3, 2].map { tabs[$0].id })
            XCTAssertEqual(store.commandBarTabs(matching: " MATCH ").count, 7)
            XCTAssertTrue(store.commandBarTabs(matching: "/6").isEmpty)
            XCTAssertEqual(store.space.tabs.count, 8)
            let provider = try XCTUnwrap(SearchProvider(name: "Video", queryURL: "https://video.example/?q={query}"))
            store.updateProfilePreferences(profileID) {
                $0.searchProviders = [provider]; $0.searchEngine = .brave
            }
            XCTAssertEqual(store.commandBarProviders(matching: " VID "), [provider])
            XCTAssertTrue(store.commandBarProviders(matching: "").isEmpty)
            store.commandBarEditsCurrentTab = false
            store.search("arbitrary words")
            XCTAssertEqual(store.selectedTab?.url.host, "search.brave.com")
            let count = store.space.tabs.count
            store.commandBarEditsCurrentTab = true
            store.search("cats & dogs", provider: provider)
            XCTAssertEqual(store.space.tabs.count, count)
            XCTAssertEqual(store.selectedTab?.url.host, "video.example")
            XCTAssertEqual(
                URLComponents(url: store.selectedTab!.url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                "cats & dogs")
            let restored = AvenStore(engine: nil, stateURL: path)
            defer { restored.shutdown() }
            XCTAssertEqual(restored.profilePreferences(profileID).searchProviders, [provider])
        }
    }
}
