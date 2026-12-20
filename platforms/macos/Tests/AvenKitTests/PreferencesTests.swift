import AvenKit
import XCTest

final class PreferencesTests: XCTestCase {
    func testSearchDefaultsToDuckDuckGoWithSuggestionsAndPreservesExplicitOptOut() throws {
        let decoder = JSONDecoder()
        let defaults = ProfilePreferences()
        XCTAssertEqual(defaults.searchEngine, .duckDuckGo)
        XCTAssertTrue(defaults.suggestions)
        XCTAssertEqual(try decoder.decode(ProfilePreferences.self, from: Data("{}".utf8)), defaults)

        let saved = Data(#"{"searchEngine":"Bing","suggestions":false}"#.utf8)
        let customized = try decoder.decode(ProfilePreferences.self, from: saved)
        XCTAssertEqual(customized.searchEngine, .duckDuckGo)
        XCTAssertFalse(customized.suggestions)
    }

    func testProfileChoicesExcludeBingButKeepOtherChromiumEngines() {
        let custom = ["name": "Work", "keyword": "notbing.com"]
        let engines = [
            ["name": "Bing", "keyword": "bing.com"],
            ["name": "Microsoft Bing", "keyword": "WWW.BING.COM"],
            custom,
        ]
        XCTAssertEqual(SearchEngine.profileChoices(in: ["searchEngines": engines]), [custom])
        XCTAssertEqual(
            SearchEngine.profileChoices(in: [:]).compactMap { $0["keyword"] },
            ["duckduckgo.com", "google.com", "search.brave.com", "ecosia.org"])
    }

    func testQuickViewHoverDefaultsToShiftAndPersistsCustomModifier() throws {
        let decoder = JSONDecoder()
        for json in ["{}", #"{"quickViewHoverModifier":"invalid"}"#] {
            XCTAssertEqual(
                try decoder.decode(BrowserPreferences.self, from: Data(json.utf8)).quickViewHoverModifier, .shift)
        }
        for modifier in QuickViewHoverModifier.allCases {
            var preferences = BrowserPreferences()
            preferences.quickViewHoverModifier = modifier
            let saved = try JSONEncoder().encode(preferences)
            XCTAssertEqual(try decoder.decode(BrowserPreferences.self, from: saved).quickViewHoverModifier, modifier)
        }
    }

    func testExtensionPinsMigrateAndValidateSavedIDs() throws {
        let decoder = JSONDecoder()
        XCTAssertTrue(try decoder.decode(ProfilePreferences.self, from: Data("{}".utf8)).pinnedExtensionIDs.isEmpty)
        let ids = ["a", "b", "c", "d"].map { String(repeating: $0, count: 32) }
        let saved = try JSONSerialization.data(withJSONObject: ["pinnedExtensionIDs": ["bad", ids[0]] + ids])
        let preferences = try decoder.decode(ProfilePreferences.self, from: saved)
        XCTAssertEqual(preferences.pinnedExtensionIDs, Array(ids.prefix(3)))
        let roundTrip = try decoder.decode(ProfilePreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(roundTrip, preferences)
    }

    func testExtensionPinsLimitAndReplaceUnavailableActions() {
        let ids = ["a", "b", "c", "d"].map { String(repeating: $0, count: 32) }
        let all = Set(ids)
        var preferences = ProfilePreferences()
        for id in ids { preferences.toggleExtensionPin(id, availableIDs: all) }
        XCTAssertEqual(preferences.pinnedExtensionIDs, Array(ids.prefix(3)))

        preferences.toggleExtensionPin(ids[3], availableIDs: all.subtracting([ids[0]]))
        XCTAssertEqual(preferences.pinnedExtensionIDs, Array(ids.dropFirst()))
        preferences.toggleExtensionPin(ids[2], availableIDs: all)
        XCTAssertEqual(preferences.pinnedExtensionIDs, [ids[1], ids[3]])
        preferences.toggleExtensionPin(ids[0], availableIDs: [])
        preferences.toggleExtensionPin("bad", availableIDs: ["bad"])
        XCTAssertEqual(preferences.pinnedExtensionIDs, [ids[1], ids[3]])
    }

    func testContentBlockingDefaultsMigrationAndValidation() throws {
        for json in ["{}", #"{"contentBlocking":"invalid","automaticSiteStyleUpdates":"invalid"}"#] {
            let settings = try JSONDecoder().decode(BrowserPreferences.self, from: Data(json.utf8))
            XCTAssertTrue(settings.contentBlocking.blockAds)
            XCTAssertTrue(settings.contentBlocking.blockTrackers)
            XCTAssertTrue(settings.contentBlocking.exceptions.isEmpty)
            XCTAssertFalse(settings.automaticSiteStyleUpdates)
        }
        let json =
            #"{"blockAds":false,"blockTrackers":true,"exceptions":[{"host":"Example.COM","allowAds":true,"allowTrackers":false},{"host":"example.com","allowAds":false,"allowTrackers":true},{"host":"chrome://settings","allowAds":true,"allowTrackers":true}]}"#
        let settings = try JSONDecoder().decode(ContentBlockingPreferences.self, from: Data(json.utf8))
        XCTAssertFalse(settings.blockAds)
        XCTAssertTrue(settings.blockTrackers)
        XCTAssertEqual(settings.exceptions, [SiteBlockingException(host: "example.com", allowAds: true)])
        XCTAssertEqual(
            try JSONDecoder().decode(ContentBlockingPreferences.self, from: JSONEncoder().encode(settings)), settings)
        XCTAssertEqual(SiteBlockingException.normalizedHost("https://WWW.Example.com.:8080/page"), "www.example.com")
        XCTAssertEqual(SiteBlockingException.normalizedHost("localhost:8080"), "localhost")
        XCTAssertEqual(SiteBlockingException.normalizedHost("[::1]:8080"), "[::1]")
        XCTAssertEqual(SiteBlockingException.normalizedHost("https://bücher.de"), "xn--bcher-kva.de")
        for input in [
            "", "https://user:pass@example.com", "chrome://settings", "file:///tmp/page", "example..com", "bad host",
        ] {
            XCTAssertNil(SiteBlockingException.normalizedHost(input), input)
        }
    }

    func testTabDragHapticsDefaultOnAndDisabledChoiceSurvivesSaving() throws {
        let decoder = JSONDecoder()
        for json in ["{}", "{\"tabDragHaptics\":\"invalid\"}"] {
            XCTAssertTrue(try decoder.decode(BrowserPreferences.self, from: Data(json.utf8)).tabDragHaptics)
        }
        var preferences = BrowserPreferences()
        preferences.tabDragHaptics = false
        let saved = try JSONEncoder().encode(preferences)
        XCTAssertFalse(try decoder.decode(BrowserPreferences.self, from: saved).tabDragHaptics)
    }

    func testWorkspaceRoundTripsThePortableQuitWarningIndependentlyOfSessionRestore() throws {
        let legacy = Data(#"{"warnBeforeQuitting":false,"restoreSession":false}"#.utf8)
        let preferences = try JSONDecoder().decode(BrowserPreferences.self, from: legacy)
        XCTAssertFalse(preferences.restoreSession)
        XCTAssertFalse(preferences.warnBeforeQuitting)
        let saved = try JSONEncoder().encode(preferences)
        var restored = try JSONDecoder().decode(BrowserPreferences.self, from: saved)
        XCTAssertFalse(restored.warnBeforeQuitting)
        restored.warnBeforeQuitting = true
        let updated = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(restored))
        XCTAssertTrue(updated.warnBeforeQuitting)
        XCTAssertFalse(updated.restoreSession)
    }
}
