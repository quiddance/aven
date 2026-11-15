import AppKit
import AvenBridge
import XCTest
@testable import AvenKit

@MainActor
final class TestPage: NSObject, AVPage {
    var permissionRequest: AVPermissionRequest? { nil }
    let identifier: String
    let nativeView = NSView()
    var openingURL: URL?
    var openingModifiers: UInt = 0
    var openingScreenPoint: NSValue?
    var openedFromContextMenu = false
    var title = "Example"
    var favicon: NSImage?
    var url: URL?
    var committedURL: URL? { url }
    var loading = false
    var blockedAds: UInt = 0
    var blockedTrackers: UInt = 0
    var requiresCloseConfirmation = false
    var loadingProgress = 1.0
    var connectionSecurity: AVConnectionSecurity = .unknown
    var hasCertificate = false
    var audioMuted = false
    var audible = false
    var mediaKind: AVMediaKind = .none
    var mediaPlaying = false
    var canTogglePlayback = false
    var canGoToPreviousTrack = false
    var canGoToNextTrack = false
    var pictureInPicture = false
    var meeting = false
    var zoomFactor = 1.0
    var findMatchCount = 0
    var findActiveMatch = 0
    var actions = [AVPageAction]()
    var findRequests = [(String, Bool, Bool)]()
    var stoppedFind = 0
    var visible = false
    var canGoBack = false
    var canGoForward = false
    var navigationHistory: [String: Any]?
    var restoredNavigation: ([String], Int)?
    var readerSnapshot: [String: Any]?
    var readerExtractions = 0
    var postponeReaderExtraction = false
    var readerCallbacks = [@Sendable ([String: Any]?) -> Void]()
    var failure: String?
    var extensionActions: [[String: Any]] = []
    func performExtensionAction(
        _ identifier: String, completion: @escaping @Sendable (AVExtensionPopup?, String?) -> Void
    ) {
        completion(nil, "No extension fixture")
    }
    var allowsClose = true
    init(_ identifier: String) { self.identifier = identifier }
    func load(_ url: URL) { self.url = url }
    private(set) var loadedWebLink = false
    func loadWebLink(_ url: URL) { loadedWebLink = true; load(url) }
    func loadLinkPreview(_ url: URL) { load(url) }
    var ignoresSiteStyles = false
    func promoteLinkPreview() {}
    func restoreNavigation(_ urls: [String], selectedIndex: Int) -> Bool {
        restoredNavigation = (urls, selectedIndex)
        url = URL(string: urls[selectedIndex])
        return true
    }
    func extractReaderArticle(_ completion: @escaping @Sendable ([String: Any]?) -> Void) {
        readerExtractions += 1
        if postponeReaderExtraction { readerCallbacks.append(completion) } else { completion(readerSnapshot) }
    }
    var screenshotViewport: NSRect { .zero }
    func captureScreenshot(in region: NSRect, completion: @escaping @Sendable (NSImage?) -> Void) {
        completion(nil)
    }
    func screenshotElement(at point: NSPoint, completion: @escaping @Sendable (NSValue?) -> Void) {
        completion(nil)
    }
    func goBack() {}
    func goForward() {}
    func reload() {}
    func stop() {}
    func perform(_ action: AVPageAction) { actions.append(action) }
    func findText(_ text: String, forward: Bool, next: Bool) { findRequests.append((text, forward, next)) }
    func stopFinding() { stoppedFind += 1; findMatchCount = 0; findActiveMatch = 0 }
    func setVisible(_ visible: Bool) { self.visible = visible }
    func resize(to size: NSSize) {}
    func focus() {}
    func requestClose(_ completion: @escaping @Sendable (Bool) -> Void) { completion(allowsClose) }
}

@MainActor
final class TestEngine: NSObject, AVEngine {
    let bridgeVersion = AVBridgeVersion
    func createPrivateSession(profile: String, completion: @escaping (AVEngine?, String?) -> Void) {
        completion(nil, "Private sessions require Chromium.")
    }
    func endPrivateSession() {}
    let chromiumVersion = "test"
    let applicationMenuItems: [NSMenuItem] = []
    weak var eventSink: AVEngineEvents?
    var remoteDebuggingEnabled = false
    var remoteDebuggingAllowed = true
    var remoteDebuggingAddress = ""
    var pending: (@Sendable (AVPage?, String?) -> Void)?
    var closed: [String] = []
    var page: TestPage?
    var deferred = false
    var createdProfiles: [String] = []
    func createPage(_ identifier: String, profile: String, completion: @escaping @Sendable (AVPage?, String?) -> Void) {
        createdProfiles.append(profile)
        let page = TestPage(identifier)
        self.page = page
        if deferred { pending = completion } else { completion(page, nil) }
    }
    func searchURL(for query: String, profile: String) -> URL? { nil }
    func suggestionURL(for query: String, profile: String) -> URL? { nil }
    var historyResults = [[String: Any]]()
    var historyFailure: String?
    var historyQueries = [(String, String)]()
    func history(
        matching query: String, profile: String,
        completion: @escaping @Sendable ([[String: Any]]?, String?) -> Void
    ) {
        historyQueries.append((query, profile))
        completion(historyResults, historyFailure)
    }
    func favicon(for url: URL, profile: String, completion: @escaping @Sendable (NSImage?) -> Void) {
        completion(nil)
    }
    func importHistory(_ rows: [[String: Any]], profile: String, completion: @escaping @Sendable (Int, String?) -> Void) {
        completion(rows.count, nil)
    }
    func importCookies(_ rows: [[String: Any]], profile: String, completion: @escaping @Sendable (Int, String?) -> Void) {
        completion(rows.count, nil)
    }
    func importPasswords(_ file: URL, profile: String, completion: @escaping @Sendable (Int, Int, String?) -> Void) {
        completion(1, 0, nil)
    }
    func profileSettings(
        _ profileID: String, changes: [String: Any], completion: @escaping @Sendable ([String: Any]?, String?) -> Void
    ) { completion(nil, nil) }
    func closePage(_ identifier: String) { closed.append(identifier) }
    var transparencyStyles = [String: String]()
    var transparencyOverrides = [String: String]()
    var opaqueStyleHosts: [String] = []
    func setTransparencyStyles(_ styles: [String: String], overrides: [String: String], opaqueHosts: [String]) {
        transparencyStyles = styles; transparencyOverrides = overrides; opaqueStyleHosts = opaqueHosts
    }
    func observeDownloads(forProfiles profileIDs: [String]) {}
    var blocksAds = false
    var blocksTrackers = false
    var blockingExceptions: [String: NSNumber] = [:]
    func setContentBlockingAds(_ ads: Bool, trackers: Bool, exceptions: [String: NSNumber]) {
        blocksAds = ads; blocksTrackers = trackers; blockingExceptions = exceptions
    }
    func performDownloadAction(_ action: String, identifier: String, resolvedPath: String) {}
}

final class AvenStoreTests: XCTestCase {
    func testContentBlockingReachesEngineAndPersistsIndependentSiteExceptions() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("workspace.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: url)
            defer { store.shutdown() }
            XCTAssertTrue(engine.blocksAds)
            XCTAssertTrue(engine.blocksTrackers)
            store.updatePreferences { $0.contentBlocking.blockAds = false }
            XCTAssertFalse(engine.blocksAds)
            XCTAssertTrue(engine.blocksTrackers)
            try store.setSiteBlockingException(SiteBlockingException(host: "HTTPS://Example.COM./page", allowAds: true))
            XCTAssertEqual(engine.blockingExceptions, ["example.com": 1])
            try store.setSiteBlockingException(SiteBlockingException(host: "example.com", allowTrackers: true))
            XCTAssertEqual(engine.blockingExceptions, ["example.com": 2])
            XCTAssertThrowsError(
                try store.setSiteBlockingException(SiteBlockingException(host: "chrome://settings", allowAds: true)))
            let restoredEngine = TestEngine()
            let restored = AvenStore(engine: restoredEngine, stateURL: url)
            defer { restored.shutdown() }
            XCTAssertFalse(restoredEngine.blocksAds)
            XCTAssertTrue(restoredEngine.blocksTrackers)
            XCTAssertEqual(restoredEngine.blockingExceptions, ["example.com": 2])
            XCTAssertFalse(restored.preferences.contentBlocking.exception(for: "sub.example.com").allowTrackers)
            restored.removeSiteBlockingException("example.com")
            XCTAssertTrue(restoredEngine.blockingExceptions.isEmpty)
            try store.setSiteBlockingException(SiteBlockingException(host: "example.com"))
            XCTAssertTrue(engine.blockingExceptions.isEmpty)
        }
    }

    func testTransparencySettingsReachEngineAndSurviveRestart() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("workspace.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: url)
            defer { store.shutdown() }
            XCTAssertTrue(engine.transparencyStyles.isEmpty)
            store.updatePreferences {
                $0.transparentWebContent = true; $0.grain = 0.4
            }
            XCTAssertFalse(engine.transparencyStyles.isEmpty)
            try store.setSiteTransparency(SiteTransparencyRule(host: "github.com", enabled: false))
            XCTAssertEqual(
                engine.transparencyOverrides["github.com"],
                TransparencyCatalog.cleanupFeatures(for: "github.com").map(\.css).joined(separator: "\n"))
            XCTAssertEqual(engine.opaqueStyleHosts, ["github.com"])
            let css = "main { background: transparent !important; }"
            try store.setSiteTransparency(SiteTransparencyRule(host: "https://example.com/page", css: css))
            XCTAssertTrue(engine.transparencyOverrides["example.com"]?.contains(css) == true)
            XCTAssertEqual(store.siteTransparencyRule(for: "sub.example.com")?.host, "example.com")
            XCTAssertNil(store.siteTransparencyRule(for: "example.com.evil.test"))
            let saved = try Workspace.load(from: url)
            XCTAssertEqual(saved.preferences?.grain, 0.4)
            XCTAssertEqual(saved.preferences?.siteTransparencyRules.count, 2)
            store.updatePreferences { $0.transparentWebContent = false }
            XCTAssertTrue(engine.transparencyStyles.isEmpty)
            XCTAssertTrue(engine.transparencyOverrides.isEmpty)
            store.updatePreferences { $0.grain = .nan }
            XCTAssertEqual(store.preferences.grain, 0.4)
            XCTAssertThrowsError(try store.setSiteTransparency(SiteTransparencyRule(host: "chrome://settings")))
            XCTAssertThrowsError(
                try store.setSiteTransparency(
                    SiteTransparencyRule(host: "example.com", css: String(repeating: "a", count: 100_001))))
            store.removeSiteTransparency("github.com")
            XCTAssertNil(store.siteTransparencyRule(for: "github.com"))
        }
    }

    func testBackgroundPageMuteChangesStayWithThatTabAndPersist() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: TestEngine(), stateURL: path)
            store.navigate("https://example.com/music")
            let music = store.selectedTab!.id, musicPage = store.selectedPage as! TestPage
            store.navigate("https://example.com/other")
            let selected = store.selectedTab!.id
            musicPage.audioMuted = true
            store.pageDidChange(music.uuidString)
            XCTAssertEqual(store.selectedTab?.id, selected)
            XCTAssertTrue(store.tab(music)?.muted == true)
            XCTAssertFalse(store.selectedPage!.audioMuted)
            XCTAssertTrue(try Workspace.load(from: path).spaces[0].tabs.first { $0.id == music }?.muted == true)
            store.toggleMute(music)
            XCTAssertFalse(musicPage.audioMuted)
            XCTAssertEqual(store.selectedTab?.id, selected)
        }
    }

    func testPictureInPictureReturnSelectsTheLiveSourceSpaceAndTab() async throws {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/meeting")
            let tab = store.selectedTab!.id, page = store.selectedPage!, space = store.space.id
            store.addSpace(name: "Other", profileID: store.space.profileID)
            store.librarySection = .downloads
            store.commandBarPresented = true
            store.pageRequestedActivation(page.identifier)
            XCTAssertEqual(store.space.id, space)
            XCTAssertEqual(store.selectedTab?.id, tab)
            XCTAssertTrue(store.selectedPage === page)
            XCTAssertNil(store.librarySection)
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(store.focusBrowserRequest, 1)
            store.pageRequestedActivation(UUID().uuidString)
            XCTAssertEqual(store.focusBrowserRequest, 1)
            store.shutdown()
        }
    }

    func testSettingsPersistAndTrafficRulesUseFirstMatchingSpace() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: path)
            let first = store.space.id
            store.addSpace(name: "Work", profileID: store.space.profileID)
            let second = store.space.id
            var specific = TrafficRule(pattern: "https://example.com/work", spaceID: second); specific.match = .prefix
            var general = TrafficRule(pattern: "example.com", spaceID: first); general.match = .host
            store.updatePreferences { $0.trafficRules = [specific, general] }
            XCTAssertEqual(store.trafficSpace(for: URL(string: "https://example.com/work/item")!)?.id, second)
            XCTAssertEqual(store.trafficSpace(for: URL(string: "https://a.example.com/")!)?.id, first)
            XCTAssertNil(store.trafficSpace(for: URL(string: "https://example.com.attacker.test/")!))
            XCTAssertNil(store.trafficSpace(for: URL(string: "file:///example.com")!))
            let loaded = try Workspace.load(from: path)
            XCTAssertEqual(loaded.preferences?.trafficRules, [specific, general])
            store.deleteSpace(second)
            XCTAssertEqual(store.preferences.trafficRules.count, 1)
        }
    }

    func testProfilePreferencesSearchAndRemovalKeepOtherProfilesIntact() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: path)
            let first = store.space.profileID
            let second = try XCTUnwrap(store.createProfile("Work", icon: "👩🏽‍💻"))
            store.updateProfilePreferences(second) {
                $0.searchEngine = .bing; $0.archiveHours = 168
            }
            XCTAssertEqual(store.profilePreferences(first).searchEngine, .duckDuckGo)
            store.addSpace(name: "Work", profileID: second)
            store.navigate("a phrase & more")
            XCTAssertEqual(store.selectedTab?.url.host, "bing.com")
            XCTAssertEqual(
                URLComponents(url: store.selectedTab!.url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                "a phrase & more")
            XCTAssertFalse(store.removeProfile(second))
            let unused = store.createProfile("Disposable")!
            XCTAssertTrue(store.removeProfile(unused))
            store.renameProfile(second, name: "  Research  ")
            XCTAssertEqual(store.workspace.profiles.first { $0.id == second }?.name, "Research")
            XCTAssertEqual(store.workspace.profiles.first { $0.id == second }?.icon, "👩🏽‍💻")
            store.editProfile(second, name: "Research", icon: "🧪")
            let saved = try Workspace.load(from: path)
            XCTAssertEqual(saved.profiles.first { $0.id == second }?.icon, "🧪")
            XCTAssertNil(saved.profiles.first { $0.id == first }?.icon)
        }
    }

    func testAutoArchiveProtectsPinsSelectedPagesAndUnloadHandlers() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/old"); let old = store.selectedTab!.id
            store.navigate("https://example.com/form"); let form = store.selectedTab!.id
            (store.pages[form] as! TestPage).requiresCloseConfirmation = true
            store.navigate("https://example.com/meeting"); let meeting = store.selectedTab!.id
            (store.pages[meeting] as! TestPage).meeting = true
            store.navigate("https://example.com/pip"); let pip = store.selectedTab!.id
            (store.pages[pip] as! TestPage).pictureInPicture = true
            store.navigate("https://example.com/pinned"); let pin = store.selectedTab!.id; store.togglePin(pin)
            store.navigate("https://example.com/selected"); let selected = store.selectedTab!.id
            for ti in store.workspace.spaces[0].tabs.indices {
                store.workspace.spaces[0].tabs[ti].lastVisitedAt = Date(timeIntervalSince1970: 0)
            }
            store.archiveInactiveTabs()
            XCTAssertNil(store.tab(old)); XCTAssertNotNil(store.tab(form)); XCTAssertNotNil(store.tab(pin));
            XCTAssertNotNil(store.tab(selected))
            XCTAssertNotNil(store.tab(meeting)); XCTAssertNotNil(store.tab(pip))
            XCTAssertEqual(store.workspace.archivedTabs?.count, 1)
            store.restoreArchivedTab(store.workspace.archivedTabs!.first!.id)
            XCTAssertEqual(store.selectedTab?.url.path, "/old")
        }
    }

    func testGlancePromotionReusesPageOnlyWithinTheSameProfile() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("state.json"))
            let page = TestPage(UUID().uuidString); page.url = URL(string: "https://example.com/live")!
            let profile = store.space.profileID, space = store.space.id
            var liveRecord = GlanceRecord(url: page.url!, title: "Live", profileID: profile)
            liveRecord.id = UUID(uuidString: page.identifier)!
            store.saveGlance(liveRecord)
            XCTAssertFalse(store.adoptPage(page, profileID: UUID(), inSpace: space))
            XCTAssertTrue(store.adoptPage(page, profileID: profile, inSpace: space))
            XCTAssertTrue(store.selectedPage === page)
            XCTAssertEqual(store.workspace.glances?.count, 0)
            XCTAssertFalse(store.adoptPage(page, profileID: profile, inSpace: space))
            let record = GlanceRecord(url: page.url!, title: "Example", profileID: profile)
            store.saveGlance(record)
            XCTAssertEqual(store.workspace.glances?.count, 1)
            store.removeGlance(record.id, archive: true)
            XCTAssertEqual(store.workspace.glances?.count, 0)
            XCTAssertEqual(store.workspace.archivedTabs?.last?.tab.url, page.url)
        }
    }

    func testRestoreDisabledKeepsWorkspaceButDoesNotLoadLastPage() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("state.json")
            let first = AvenStore(engine: nil, stateURL: path)
            first.navigate("https://example.com/retained")
            first.updatePreferences { $0.restoreSession = false }
            let engine = TestEngine(), restored = AvenStore(engine: engine, stateURL: path)
            XCTAssertEqual(restored.space.tabs.count, 1)
            XCTAssertNil(restored.selectedTab)
            XCTAssertTrue(engine.createdProfiles.isEmpty)
        }
    }

    func testLinkPresentationFollowsSettingsAndRespectsBackgroundClicks() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/"); let opener = store.selectedTab!.id; store.togglePin(opener)
            let target = URL(string: "https://other.test/")!
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: []))
            XCTAssertEqual(
                store.linkPresentation(target, opener: opener, modifiers: [], opensNewPage: true), .quickView)
            XCTAssertEqual(
                store.linkPresentation(
                    URL(string: "https://example.com/same")!, opener: opener, modifiers: [], opensNewPage: true),
                .quickView)
            XCTAssertNil(
                store.linkPresentation(target, opener: opener, modifiers: [], fromContextMenu: true, opensNewPage: true)
            )
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: .command, opensNewPage: true))
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: [], fromContextMenu: true))
            XCTAssertNil(
                store.linkPresentation(target, opener: opener, modifiers: [.command, .option], fromContextMenu: true))
            XCTAssertNil(
                store.linkPresentation(URL(string: "https://example.com/same")!, opener: opener, modifiers: []))
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: .command))
            XCTAssertEqual(store.linkPresentation(target, opener: opener, modifiers: .shift), .quickView)
            XCTAssertEqual(store.linkPresentation(target, opener: opener, modifiers: [.command, .option]), .glance)
            XCTAssertNil(store.linkPresentation(URL(string: "chrome://settings")!, opener: opener, modifiers: .shift))
            store.togglePin(opener)
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: [], opensNewPage: true))
            XCTAssertEqual(store.linkPresentation(target, opener: opener, modifiers: .shift), .quickView)
            store.updatePreferences {
                $0.quickViewPinnedLinks = false; $0.quickViewShiftClick = false; $0.glanceModifierClick = false
            }
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: [], opensNewPage: true))
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: .shift))
            XCTAssertNil(store.linkPresentation(target, opener: opener, modifiers: [.command, .option]))
        }
    }

    func testSettingsMigrationUsesDefaultsForMissingOrInvalidFields() throws {
        let preferences = try JSONDecoder().decode(
            BrowserPreferences.self,
            from: Data("{\"glanceArchiveHours\":-1,\"icon\":\"unknown\"}".utf8))
        XCTAssertTrue(preferences.restoreSession)
        XCTAssertEqual(preferences.glanceArchiveHours, 6); XCTAssertEqual(preferences.icon, "ivory")
        let legacy = try JSONDecoder().decode(
            BrowserPreferences.self, from: Data("{\"peekShiftClick\":false,\"peekPinnedLinks\":false}".utf8))
        XCTAssertFalse(legacy.quickViewShiftClick); XCTAssertFalse(legacy.quickViewPinnedLinks)
        let profile = try JSONDecoder().decode(ProfilePreferences.self, from: Data("{\"archiveHours\":168}".utf8))
        XCTAssertEqual(profile.archiveHours, 168); XCTAssertEqual(profile.searchEngine, .duckDuckGo)
    }

    func testSearchSuggestionParserHandlesProviderFormatsAndMalformedInput() {
        XCTAssertEqual(SearchSuggestions.parse(Data("[\"a\",[\"one\",\"one\",\"two\"]]".utf8)), ["one", "two"])
        XCTAssertEqual(
            SearchSuggestions.parse(Data("[{\"phrase\":\"one\"},{\"phrase\":\"two\"}]".utf8)), ["one", "two"])
        XCTAssertTrue(SearchSuggestions.parse(Data("[123,null]".utf8)).isEmpty)
        XCTAssertTrue(SearchSuggestions.parse(Data("not JSON".utf8)).isEmpty)
    }

    func testLibraryHidesAndRetainsPageAndClearTargetsItsSpace() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/retained")
            let firstSpace = store.space.id, firstTab = store.selectedTab!.id
            let page = store.selectedPage as! TestPage
            store.addSpace(name: "Other", profileID: store.space.profileID)
            let otherSpace = store.space.id
            store.navigate("https://example.com/clear")
            let clearedTab = store.selectedTab!.id
            store.selectSpace(firstSpace)
            store.toggleSidebar()
            for section in LibrarySection.allCases {
                store.librarySection = section
                XCTAssertTrue(store.sidebarShown)
                XCTAssertFalse(page.visible)
                XCTAssertTrue(store.selectedPage === page)
            }
            store.clearTabs(inSpace: otherSpace)
            XCTAssertNil(store.tab(clearedTab))
            XCTAssertEqual(store.space.id, firstSpace)
            XCTAssertEqual(store.selectedTab?.id, firstTab)
            XCTAssertEqual(store.workspace.archivedTabs?.last?.tab.id, clearedTab)
            store.librarySection = nil
            XCTAssertFalse(store.sidebarShown)
            XCTAssertTrue(page.visible)
        }
    }

    func testToastReplacementIgnoresOldDismissalsAndDoesNotPersist() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            store.navigate("https://example.com")
            let workspace = store.workspace
            store.showToast("First")
            let first = try XCTUnwrap(store.toast)
            store.showToast("Second", symbol: "link")
            let second = try XCTUnwrap(store.toast)
            XCTAssertNotEqual(first.id, second.id)
            store.dismissToast(first.id)
            XCTAssertEqual(store.toast, second)
            XCTAssertEqual(store.workspace, workspace)
            XCTAssertNil(AvenStore(engine: nil, stateURL: state).toast)
            store.dismissToast(second.id)
            XCTAssertNil(store.toast)
            store.showToast("Second")
            XCTAssertNotEqual(store.toast?.id, second.id)
            store.shutdown()
            XCTAssertNil(store.toast)
        }
    }

    func testCopyAndDuplicateFeedbackTargetsTheRequestedTab() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let store = AvenStore(
                engine: nil, stateURL: directory.appendingPathComponent("state.json"), pasteboard: pasteboard)
            store.navigate("https://example.com/a")
            let first = store.selectedTab!.id
            store.navigate("https://example.com/b(c)")
            let selected = store.selectedTab!.id
            store.renameTab(selected, name: "B [tab]")
            store.copyLink(first)
            XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/a")
            XCTAssertEqual(store.toast?.message, "Link copied")
            XCTAssertEqual(store.selectedTab?.id, selected)
            store.performCommand(.copyMarkdown)
            XCTAssertEqual(pasteboard.string(forType: .string), "[B \\[tab\\]](https://example.com/b%28c%29)")
            XCTAssertEqual(store.toast?.message, "Link copied as Markdown")
            store.performCommand(.copyQuote)
            XCTAssertEqual(pasteboard.string(forType: .string), "> B [tab]\nhttps://example.com/b(c)")
            XCTAssertEqual(store.toast?.message, "Link copied as quote")
            let copied = store.toast
            store.copyLink(UUID())
            store.copyLink(first, format: .reload)
            XCTAssertEqual(store.toast, copied)
            store.copyLink("https://example.com/file.zip")
            XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/file.zip")
            XCTAssertEqual(store.toast?.message, "Link copied")
            let duplicate = try XCTUnwrap(store.duplicateTab(first))
            XCTAssertEqual(store.selectedTab?.id, duplicate)
            XCTAssertEqual(store.selectedTab?.url, store.tab(first)?.url)
            XCTAssertEqual(store.toast?.message, "Tab duplicated")
            let duplicated = store.toast
            XCTAssertNil(store.duplicateTab(UUID()))
            XCTAssertEqual(store.toast, duplicated)
        }
    }

    func testFindCommandsFollowTheSelectedPageAndDismissWhenLeavingIt() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/a")
            let a = store.selectedTab!.id, pageA = engine.page!
            store.navigate("https://example.com/b")
            let b = store.selectedTab!.id, pageB = engine.page!
            store.selectTab(a)
            store.performCommand(.find); store.findQuery = "needle"
            XCTAssertTrue(store.findPresented)
            XCTAssertEqual(pageA.findRequests.last?.0, "needle")
            store.performCommand(.findNext)
            XCTAssertEqual(pageA.findRequests.last?.2, true)
            store.performCommand(.findPrevious)
            XCTAssertEqual(pageA.findRequests.last?.1, false)
            store.selectTab(b)
            XCTAssertFalse(store.findPresented)
            XCTAssertGreaterThan(pageA.stoppedFind, 0)
            store.performCommand(.find)
            XCTAssertEqual(pageB.findRequests.last?.0, "needle")
            store.performCommand(.openLocation)
            XCTAssertFalse(store.findPresented)
            XCTAssertTrue(store.commandBarPresented)
            store.performCommand(.newTab)
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(store.space.tabs.count, 2)
            store.performCommand(.find)
            store.performCommand(.closeTab)
            XCTAssertFalse(store.findPresented)
            XCTAssertNil(store.tab(b))
        }
    }

    func testCloseTabRequestsWindowCloseOnlyAfterTheLastOpenTab() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            let firstSpace = store.space.id
            store.navigate("https://example.com/pin")
            let pin = try XCTUnwrap(store.selectedTab?.id)
            store.togglePin(pin)
            store.closeTab(pin)
            store.navigate("https://example.com/first")
            let last = try XCTUnwrap(store.selectedTab?.id)
            store.addSpace(name: "Other Space", profileID: store.space.profileID)
            store.navigate("https://example.com/other")

            var closeRequests = 0
            store.closeSelectedTab { closeRequests += 1 }
            XCTAssertEqual(closeRequests, 0)
            store.selectSpace(firstSpace)
            let page = try XCTUnwrap(store.pages[last] as? TestPage)
            page.allowsClose = false
            store.closeSelectedTab { closeRequests += 1 }
            XCTAssertEqual(closeRequests, 0)
            XCTAssertNotNil(store.tab(last))

            page.allowsClose = true
            store.showCommandBar()
            store.closeSelectedTab { closeRequests += 1 }
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(closeRequests, 0)
            store.closeSelectedTab { closeRequests += 1 }
            XCTAssertEqual(closeRequests, 1)
            XCTAssertNil(store.selectedTab)
            XCTAssertNil(store.tab(last))
            XCTAssertEqual(store.tab(pin)?.pinned, true)
            XCTAssertNil(store.pages[pin])
            XCTAssertEqual(store.workspace.archivedTabs?.last?.tab.id, last)
        }
    }

    func testClearShortcutKeepsPinsAudibleTabsAndCancelledUnloads() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/audio")
            let audio = store.selectedTab!.id; engine.page!.audible = true
            store.navigate("https://example.com/meeting")
            let meeting = store.selectedTab!.id; engine.page!.meeting = true
            store.navigate("https://example.com/pip")
            let pip = store.selectedTab!.id; engine.page!.pictureInPicture = true
            store.navigate("https://example.com/unsaved")
            let unsaved = store.selectedTab!.id; engine.page!.allowsClose = false
            store.navigate("https://example.com/closed")
            let closed = store.selectedTab!.id
            store.navigate("https://example.com/pin")
            let pin = store.selectedTab!.id; store.togglePin(pin)
            store.performCommand(.clearTabs)
            XCTAssertEqual(Set(store.space.tabs.map(\.id)), [audio, meeting, pip, unsaved, pin])
            XCTAssertEqual(store.workspace.archivedTabs?.map(\.tab.id), [closed])
            XCTAssertEqual(engine.closed, [closed.uuidString])
            try store.workspace.validate()
        }
    }

    func testResetSpacePinsIsCancelledAtomicallyAndKeepsRegularTabs() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/pin")
            let pin = store.selectedTab!.id; store.togglePin(pin)
            let page = engine.page!
            page.url = URL(string: "https://example.com/away")!; store.pageDidChange(pin.uuidString)
            store.navigate("https://example.com/regular")
            let regular = store.selectedTab!.id
            page.allowsClose = false
            let before = store.workspace
            store.performCommand(.resetSpacePins)
            XCTAssertEqual(store.workspace, before)
            XCTAssertTrue(engine.closed.isEmpty)
            page.allowsClose = true
            store.performCommand(.resetSpacePins)
            XCTAssertEqual(store.tab(pin)?.url.absoluteString, "https://example.com/pin")
            XCTAssertNotNil(store.tab(regular))
            XCTAssertEqual(engine.closed, [pin.uuidString])
        }
    }

    func testBackgroundOpacityPersistsResetsAndRejectsInvalidChanges() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            store.navigate("https://example.com")
            let spaces = store.workspace.spaces
            XCTAssertEqual(store.backgroundOpacity, Workspace.defaultBackgroundOpacity)
            for opacity in [0.0, 0.3, 1.0] {
                try store.setBackgroundOpacity(opacity)
                XCTAssertEqual(AvenStore(engine: nil, stateURL: state).backgroundOpacity, opacity)
            }
            let saved = try Data(contentsOf: state)
            for opacity in [-0.1, 1.1, Double.nan, .infinity, -.infinity] {
                XCTAssertThrowsError(try store.setBackgroundOpacity(opacity))
                XCTAssertEqual(store.backgroundOpacity, 1)
                XCTAssertEqual(try Data(contentsOf: state), saved)
            }
            try store.setBackgroundOpacity(nil)
            let restored = AvenStore(engine: nil, stateURL: state)
            XCTAssertNil(restored.workspace.backgroundOpacity)
            XCTAssertEqual(restored.backgroundOpacity, Workspace.defaultBackgroundOpacity)
            XCTAssertEqual(restored.workspace.spaces, spaces)
        }
    }

    func testSidebarCollapseAndPositionPersistWhileHoverRevealIsTemporary() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            XCTAssertTrue(store.sidebarVisible)
            XCTAssertEqual(store.sidebarPosition, .left)
            store.setSidebarRevealed(true)
            XCTAssertFalse(store.sidebarRevealed)
            store.toggleSidebar()
            XCTAssertFalse(store.sidebarShown)
            for position in [SidebarPosition.left, .right] {
                store.setSidebarPosition(position)
                XCTAssertFalse(store.sidebarRevealed)
                store.setSidebarRevealed(true)
                XCTAssertTrue(store.sidebarShown)
                XCTAssertFalse(store.sidebarVisible)
                let restored = AvenStore(engine: nil, stateURL: state)
                XCTAssertEqual(restored.sidebarPosition, position)
                XCTAssertFalse(restored.sidebarShown)
                store.setSidebarRevealed(false)
                XCTAssertFalse(store.sidebarShown)
            }
            store.setSidebarRevealed(true)
            store.librarySection = .downloads
            XCTAssertFalse(store.sidebarRevealed)
            store.setSidebarRevealed(true)
            XCTAssertFalse(store.sidebarRevealed)
            store.showCommandBar()
            store.setSidebarRevealed(true)
            XCTAssertFalse(store.sidebarRevealed)
            store.commandBarPresented = false
            store.setSidebarRevealed(true)
            store.toggleSidebar()
            XCTAssertTrue(store.sidebarVisible)
            XCTAssertFalse(store.sidebarRevealed)
            XCTAssertTrue(AvenStore(engine: nil, stateURL: state).sidebarVisible)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testCommandNavigationSearchesAndPersistsInternalPagesInTheCurrentTab() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            store.navigate("site:example.com question & answer")
            let id = store.selectedTab!.id
            XCTAssertEqual(
                URLComponents(url: engine.page!.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                "site:example.com question & answer")
            store.commandBarEditsCurrentTab = true
            store.navigate("chrome://settings")
            XCTAssertEqual(store.selectedTab!.id, id)
            XCTAssertEqual(store.space.tabs.count, 1)
            XCTAssertEqual(engine.page!.url?.absoluteString, "chrome://settings")
            store.togglePin(id)
            store.editPinnedURL(id, address: "chrome://downloads")
            XCTAssertEqual(store.selectedTab!.pinnedURL?.absoluteString, "chrome://downloads")
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testRegularTabTitleFollowsLinksAndCommandBarNavigation() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
            store.navigate("https://example.com/start")
            let id = try XCTUnwrap(store.selectedTab?.id)
            let page = try XCTUnwrap(engine.page)
            page.title = "Start page"
            store.pageDidChange(page.identifier)
            store.renameTab(id, name: "Start page")
            XCTAssertNil(store.selectedTab?.customTitle)
            store.renameTab(id, name: "My start page")
            XCTAssertEqual(store.selectedTab?.displayTitle, "My start page")

            page.url = URL(string: "https://example.com/linked")
            page.title = "Linked page"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.selectedTab?.displayTitle, "Linked page")

            store.performCommand(.openLocation)
            store.navigate("https://example.com/typed")
            XCTAssertEqual(store.selectedTab?.id, id)
            XCTAssertEqual(page.url?.absoluteString, "https://example.com/typed")
            page.title = "Typed page"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.selectedTab?.displayTitle, "Typed page")

            page.url = URL(string: "https://example.com/start")
            page.title = "Start page"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.selectedTab?.displayTitle, "My start page")
        }
    }

    func testArchivedRegularTabRestoresWithoutChangingProfileOrArchivingPins() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            let original = store.selectedTab!.id, profile = store.space.profileID
            store.closeTab(original)
            XCTAssertEqual(store.workspace.archivedTabs?.count, 1)
            store.librarySection = .archived
            store.restoreArchivedTab(store.workspace.archivedTabs![0].id)
            XCTAssertNil(store.librarySection)
            XCTAssertEqual(store.space.profileID, profile)
            XCTAssertEqual(store.selectedTab?.url.host, "example.com")
            XCTAssertTrue(store.workspace.archivedTabs!.isEmpty)
            store.placeTab(store.selectedTab!.id, in: .pins)
            store.closeTab(store.selectedTab!.id)
            XCTAssertTrue(store.workspace.archivedTabs!.isEmpty)
            try store.workspace.validate()
        }
    }

    func testArchiveRestorationKeepsOriginalProfileAfterSpaceReassignment() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            let profile = store.space.profileID
            store.navigate("https://example.com")
            store.closeTab(store.selectedTab!.id)
            let archived = store.workspace.archivedTabs![0]
            store.addProfile(name: "Other", assigningTo: store.space.id)
            XCTAssertNotEqual(store.space.profileID, profile)
            store.restoreArchivedTab(archived.id)
            XCTAssertEqual(store.space.profileID, profile)
            XCTAssertEqual(store.selectedTab?.url.host, "example.com")
            XCTAssertEqual(store.workspace.spaces.count, 2)
            XCTAssertTrue(store.workspace.archivedTabs!.isEmpty)
            try store.workspace.validate()
        }
    }

    func testBackgroundColumnActionsTargetTheirSpaceWithoutChangingActiveSpace() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            let active = store.space.id
            store.addSpace(name: "Background", profileID: store.space.profileID)
            let background = store.space.id
            store.navigate("https://example.com/saved")
            let id = store.selectedTab!.id
            store.placeTab(id, in: .pins)
            store.addFolder(name: "Old")
            let folder = store.space.folders[0].id
            store.selectSpace(active)
            store.spacesManagerPresented = true
            store.renameTab(id, name: "New title")
            store.setTabIcon(id, icon: "🌿")
            store.editPinnedURL(id, address: "https://example.com/new-pin")
            store.toggleMute(id)
            store.renameFolder(folder, name: "New folder", inSpace: background)
            store.setFolderIcon(folder, icon: "🧪", inSpace: background)
            store.toggleFolder(folder, inSpace: background)
            XCTAssertEqual(store.space.id, active)
            XCTAssertEqual(store.tab(id)!.displayTitle, "New title")
            XCTAssertEqual(store.tab(id)!.pinnedURL?.path, "/new-pin")
            XCTAssertEqual(store.tab(id)!.icon, "🌿")
            XCTAssertEqual(store.tab(id)!.muted, true)
            XCTAssertEqual(store.workspace.spaces[1].folders[0].name, "New folder")
            XCTAssertEqual(store.workspace.spaces[1].folders[0].icon, "🧪")
            XCTAssertTrue(store.workspace.spaces[1].folders[0].collapsed)
            store.closeTab(id)
            XCTAssertNil(store.workspace.spaces[1].selectedTabID)
            XCTAssertEqual(store.space.id, active)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testManagerDropIntoAnotherProfilesFolderHonorsUnloadAndKeepsActiveSpace() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            store.navigate("https://example.com")
            let source = store.space.id, moving = store.selectedTab!.id, page = engine.page!
            store.addProfile(name: "Work")
            let destination = store.space.id
            store.addFolder(name: "Projects")
            let folder = store.space.folders[0].id
            store.selectSpace(source)
            store.spacesManagerPresented = true
            page.allowsClose = false
            XCTAssertTrue(store.placeTab(moving, in: .folder(folder), inSpace: destination))
            XCTAssertNotNil(store.tab(moving))
            XCTAssertTrue(store.workspace.spaces[1].tabs.isEmpty)
            page.allowsClose = true
            XCTAssertTrue(store.placeTab(moving, in: .folder(folder), inSpace: destination))
            XCTAssertEqual(store.space.id, source)
            XCTAssertTrue(store.spacesManagerPresented)
            XCTAssertNil(store.tab(moving))
            let copy = store.workspace.spaces[1].tabs[0]
            XCTAssertNotEqual(copy.id, moving)
            XCTAssertTrue(copy.pinned)
            XCTAssertEqual(copy.folderID, folder)
            XCTAssertEqual(engine.closed, [moving.uuidString])
            XCTAssertEqual(engine.createdProfiles.count, 1)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testDroppingOntoPinGroupsOnlyAfterNamingAndUnloadApproval() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/moving")
            let source = store.space.id, moving = store.selectedTab!.id, page = engine.page!
            store.addProfile(name: "Work")
            store.navigate("https://example.com/target")
            let target = store.selectedTab!.id
            store.placeTab(target, in: .pins)
            store.renameTab(target, name: "Target")
            store.selectSpace(source)
            store.spacesManagerPresented = true
            store.groupTabs(moving, withPinned: target, name: " ")
            XCTAssertTrue(store.workspace.spaces[1].folders.isEmpty)
            page.allowsClose = false
            store.groupTabs(moving, withPinned: target, name: "Research")
            XCTAssertTrue(store.workspace.spaces[1].folders.isEmpty)
            XCTAssertNotNil(store.tab(moving))
            page.allowsClose = true
            store.groupTabs(moving, withPinned: target, name: "Research")
            let destination = store.workspace.spaces[1]
            XCTAssertEqual(destination.folders.count, 1)
            XCTAssertEqual(destination.folders[0].name, "Research")
            XCTAssertEqual(destination.tabs.count, 2)
            XCTAssertTrue(destination.tabs.allSatisfy { $0.pinned && $0.folderID == destination.folders[0].id })
            XCTAssertEqual(store.tab(target)!.displayTitle, "Target")
            XCTAssertEqual(store.space.id, source)
            XCTAssertNil(store.tab(moving))
            try store.workspace.validate()
        }
    }

    func testManagerHidesPagesAndDefersOpeningColumnsUntilReturning() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            let first = engine.page!
            XCTAssertTrue(first.visible)
            store.spacesManagerPresented = true
            XCTAssertFalse(first.visible)
            store.addSpace(name: "Other", profileID: store.space.profileID)
            store.navigate("https://example.org")
            let second = store.selectedTab!.id
            XCTAssertNil(store.pages[second])
            XCTAssertEqual(engine.createdProfiles.count, 1)
            store.spacesManagerPresented = false
            XCTAssertNotNil(store.pages[second])
            XCTAssertTrue((store.pages[second] as! TestPage).visible)
            XCTAssertFalse(first.visible)
        }
    }

    func testTabsMoveBetweenEssentialsPinsFoldersAndRegularTabsWithoutLosingPinEdits() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            store.navigate("https://example.com/home")
            let id = store.selectedTab!.id
            XCTAssertTrue(store.placeTab(id, in: .essentials))
            store.renameTab(id, name: " My page ")
            store.setTabIcon(id, icon: "🌱")
            store.commandBarEditsCurrentTab = true
            store.navigate("https://example.com/elsewhere")
            XCTAssertEqual(store.selectedTab!.displayTitle, "My page")
            XCTAssertEqual(store.selectedTab!.pinnedURL?.path, "/home")
            store.addFolder(name: "Dev")
            let folder = store.space.folders[0].id
            XCTAssertTrue(store.placeTab(id, in: .folder(folder)))
            XCTAssertFalse(store.selectedTab!.isEssential)
            XCTAssertTrue(store.selectedTab!.pinned)
            store.renameFolder(folder, name: " Projects ")
            store.setFolderIcon(folder, icon: "🛠️")
            store.toggleFolder(folder)
            XCTAssertEqual(store.space.folders[0].name, "Projects")
            XCTAssertEqual(store.space.folders[0].icon, "🛠️")
            XCTAssertTrue(store.space.folders[0].collapsed)
            store.editPinnedURL(id, address: "javascript:alert(1)")
            XCTAssertEqual(store.selectedTab!.pinnedURL?.path, "/home")
            store.replacePinnedURL(id)
            XCTAssertEqual(store.selectedTab!.pinnedURL?.path, "/elsewhere")
            store.editPinnedURL(id, address: "https://example.com/saved")
            XCTAssertEqual(store.selectedTab!.pinnedURL?.path, "/saved")
            XCTAssertEqual(store.selectedTab!.url.path, "/elsewhere")
            XCTAssertTrue(store.placeTab(id, in: .pins))
            XCTAssertNil(store.selectedTab!.folderID)
            XCTAssertEqual(store.selectedTab!.icon, "🌱")
            XCTAssertFalse(store.placeTab(id, in: .folder(UUID())))
            store.commandBarEditsCurrentTab = false
            store.navigate("https://example.org")
            let second = store.selectedTab!.id
            store.placeTab(id, in: .pins, before: second)
            XCTAssertEqual(store.space.tabs.map(\.id), [id, second])
            store.placeTab(id, in: .tabs)
            XCTAssertFalse(store.tab(id)!.pinned)
            XCTAssertNil(store.tab(id)!.pinnedURL)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testReturnToPinnedURLKeepsThePageAndWaitsForNativeNavigation() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com/home")
            let id = store.selectedTab!.id
            store.placeTab(id, in: .pins)
            let saved = store.tab(id)!.pinnedURL
            store.commandBarEditsCurrentTab = true
            store.navigate("https://example.com/settings")
            let away = store.tab(id)!.url
            let page = TestPage(id.uuidString); page.url = away; page.title = "Settings"
            store.pages[id] = page
            store.pageDidChange(id.uuidString)
            XCTAssertTrue(store.tab(id)!.isAwayFromPinnedURL)
            store.returnToPinnedURL(id)
            XCTAssertTrue(store.pages[id] === page)
            XCTAssertEqual(store.selectedTab?.id, id)
            XCTAssertEqual(page.url, saved)
            XCTAssertEqual(store.tab(id)!.url, away, "The current URL must wait for a native navigation event")
            page.title = "Home"
            store.pageDidChange(id.uuidString)
            XCTAssertFalse(store.tab(id)!.isAwayFromPinnedURL)
            XCTAssertEqual(store.tab(id)!.pinnedURL, saved)
            XCTAssertEqual(store.workspace.archivedTabs?.count ?? 0, 0)
            store.pages.removeValue(forKey: id)
            store.commandBarEditsCurrentTab = true
            store.navigate(away.absoluteString)
            store.returnToPinnedURL(id)
            XCTAssertEqual(store.tab(id)!.url, saved)
            XCTAssertEqual(store.selectedTab?.id, id)
        }
    }

    func testEssentialsLimitRejectsAnAdditionWithoutLosingTheTabAndAllowsReordering() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            for index in 0..<AvenSpace.essentialsLimit {
                store.navigate("https://example.com/\(index)")
                XCTAssertTrue(store.placeTab(store.selectedTab!.id, in: .essentials))
            }
            let first = store.space.tabs.first!.id
            store.navigate("https://example.com/overflow")
            let overflow = store.selectedTab!.id
            let original = store.space.tabs.map(\.id)
            XCTAssertFalse(store.placeTab(overflow, in: .essentials))
            XCTAssertEqual(store.space.tabs.map(\.id), original)
            XCTAssertFalse(store.tab(overflow)!.pinned)
            XCTAssertEqual(store.toast?.message, "Essentials is full")
            XCTAssertTrue(store.placeTab(first, in: .essentials))
            XCTAssertTrue(store.placeTab(first, in: .tabs))
            XCTAssertTrue(store.placeTab(overflow, in: .essentials))
            XCTAssertEqual(store.space.tabs.filter(\.isEssential).count, 12)
            XCTAssertEqual(Set(store.space.tabs.map(\.id)), Set(original))
            let fullSpace = store.space.id
            store.addSpace(name: "Other", profileID: store.space.profileID)
            let otherSpace = store.space.id
            store.navigate("https://example.com/other-space")
            let other = store.selectedTab!.id
            XCTAssertTrue(store.placeTab(other, in: .essentials))
            store.moveTab(other, toSpace: fullSpace, activate: false)
            XCTAssertEqual(store.space(containingTab: other)?.id, otherSpace)
            XCTAssertEqual(store.workspace.spaces.first { $0.id == fullSpace }!.tabs.filter(\.isEssential).count, 12)
        }
    }

    func testMovesKeepSameProfilePagesAndRecreateCrossProfilePagesWithUnloadApproval() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            store.navigate("https://example.com")
            let id = store.selectedTab!.id, page = engine.page!
            store.placeTab(id, in: .essentials)
            store.addSpace(name: "Same", profileID: store.space.profileID)
            store.moveTab(id, toSpace: store.space.id)
            XCTAssertEqual(store.selectedTab!.id, id)
            XCTAssertTrue(store.pages[id] === page)
            XCTAssertTrue(engine.closed.isEmpty)
            store.addProfile(name: "Work")
            let target = store.space.id
            page.allowsClose = false
            store.moveTab(id, toSpace: target)
            XCTAssertNotNil(store.tab(id))
            XCTAssertTrue(store.space.tabs.isEmpty)
            page.allowsClose = true
            store.moveTab(id, toSpace: target)
            XCTAssertNil(store.tab(id))
            XCTAssertTrue(store.selectedTab!.isEssential)
            XCTAssertNotEqual(store.selectedTab!.id, id)
            XCTAssertEqual(engine.closed, [id.uuidString])
            XCTAssertEqual(engine.createdProfiles.last, store.space.profileID.uuidString)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testPrivateWorkspaceLeavesRegularStateAndDownloadsOnDiskUntouched() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("workspace.json")
            let normal = Workspace()
            try normal.save(to: state)
            var profile = normal.profiles[0]
            var preferences = ProfilePreferences()
            preferences.suggestions = true
            profile.preferences = preferences
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state, privateProfile: profile)
            defer { store.shutdown() }

            XCTAssertTrue(store.isPrivate)
            XCTAssertEqual(store.space.profileID, profile.id)
            XCTAssertFalse(store.profilePreferences(profile.id).suggestions)
            try store.setBackgroundOpacity(0.25)
            XCTAssertEqual(store.backgroundOpacity, 1)
            store.updatePreferences { $0.transparentWebContent = true }
            try store.setSiteTransparency(SiteTransparencyRule(host: "github.com", enabled: true))
            XCTAssertTrue(engine.transparencyStyles.isEmpty)
            XCTAssertTrue(engine.transparencyOverrides.isEmpty)

            store.navigate("https://example.com/private-only")
            let tab = try XCTUnwrap(store.selectedTab)
            store.performCommand(.pinTab)
            XCTAssertEqual(store.selectedTab?.pinned, false)
            XCTAssertFalse(store.placeTab(tab.id, in: .essentials))
            XCTAssertTrue(store.placeTab(tab.id, in: .tabs))
            store.performCommand(.newSpace)
            XCTAssertNil(store.requestedEditor)
            store.addSpace(name: "Other Space", profileID: profile.id)
            store.addFolder(name: "Test Folder")
            XCTAssertEqual(store.workspace.spaces.count, 1)
            XCTAssertTrue(store.space.folders.isEmpty)
            store.librarySection = .downloads
            store.performCommand(.spaces)
            store.librarySection = .spaces
            XCTAssertEqual(store.librarySection, .downloads)
            store.librarySection = nil
            store.performCommand(.closeTab)
            XCTAssertEqual(store.workspace.archivedTabs?.count, 1)
            XCTAssertEqual(try Workspace.load(from: state), normal)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["workspace.json"])
        }
    }

    func testSplitFocusMuteDuplicateAndClosingKeepWorkspaceConsistent() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            let first = store.selectedTab!.id
            store.placeTab(first, in: .pins)
            store.openInSplit(first)
            let pair = store.space.splitTabIDs!
            XCTAssertEqual(pair.count, 2)
            XCTAssertNotEqual(pair[0], pair[1])
            XCTAssertTrue((store.pages[pair[0]] as! TestPage).visible)
            XCTAssertTrue((store.pages[pair[1]] as! TestPage).visible)
            store.pageDidFocus(pair[1].uuidString)
            XCTAssertEqual(store.selectedTab!.id, pair[1])
            store.toggleMute(pair[1])
            XCTAssertTrue(store.selectedPage!.audioMuted)
            XCTAssertEqual(store.selectedTab!.muted, true)
            store.performCommand(.closeTab)
            XCTAssertNil(store.space.splitTabIDs)
            XCTAssertEqual(store.selectedTab!.id, first)
            XCTAssertNotNil(store.duplicateTab(first))
            XCTAssertFalse(store.selectedTab!.pinned)
            XCTAssertEqual(store.space.tabs.count, 2)
            try store.workspace.validate()
        }
    }

    func testSplitCommandAddsExistingTabsAndSearchesAndKeepsRemainingTilesOnClose() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            defer { store.shutdown() }
            store.navigate("https://example.com/one")
            store.navigate("https://example.com/two")
            let first = store.space.tabs[0].id
            let second = try XCTUnwrap(store.selectedTab?.id)

            store.performCommand(.addSplit)
            XCTAssertTrue(store.commandBarAddsSplit)
            XCTAssertEqual(store.commandBarTabs(matching: "").map(\.id), [first])
            store.commandBarPresented = false
            XCTAssertNil(store.space.splitTabIDs)

            store.performCommand(.addSplit)
            store.addTabToSplit(first)
            store.commandBarPresented = false
            XCTAssertEqual(store.visibleTabIDs, [second, first])

            store.performCommand(.addSplit)
            store.navigate("https://example.com/three", addingSplit: true)
            let third = try XCTUnwrap(store.selectedTab?.id)
            XCTAssertEqual(store.space.splitLayout, .columns)
            store.applySplit([first, third, second], layout: .topRow, focus: third)
            XCTAssertEqual(try Workspace.load(from: state).spaces[0].splitLayout, .topRow)

            store.performCommand(.addSplit)
            store.search("fourth tile", addingSplit: true)
            let fourth = try XCTUnwrap(store.selectedTab?.id)
            XCTAssertEqual(store.space.splitLayout, .grid)
            XCTAssertEqual(store.visibleTabIDs, [first, third, second, fourth])
            XCTAssertFalse(store.canAddSplit)
            store.performCommand(.addSplit)
            XCTAssertFalse(store.commandBarPresented)

            store.unsplitTab(second)
            XCTAssertNotNil(store.tab(second))
            XCTAssertEqual(store.visibleTabIDs, [first, third, fourth])
            XCTAssertEqual(store.selectedTab?.id, fourth)
            store.closeTab(fourth)
            XCTAssertNil(store.tab(fourth))
            XCTAssertEqual(store.visibleTabIDs, [first, third])
            XCTAssertEqual(store.selectedTab?.id, first)
            try store.workspace.validate()
        }
    }

    func testSplitRotationCyclesEveryLayoutWithoutChangingItsShapeOrFocus() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            defer { store.shutdown() }
            for index in 0..<4 { store.navigate("https://example.com/\(index)") }
            let tabs = store.space.tabs.map(\.id)
            for (layout, slots) in [
                (SplitLayout.sideBySide, [1, 0]), (.stacked, [1, 0]), (.columns, [2, 0, 1]),
                (.leadingColumn, [2, 0, 1]), (.trailingColumn, [1, 2, 0]),
                (.topRow, [1, 2, 0]), (.bottomRow, [2, 0, 1]), (.grid, [2, 0, 3, 1]),
            ] {
                let ids = Array(tabs.prefix(layout.tileCount))
                store.applySplit(ids, layout: layout, focus: ids[0])
                let original = try XCTUnwrap(store.space.activeSplit)
                store.performCommand(.rotateSplits)
                XCTAssertEqual(store.visibleTabIDs, slots.map { ids[$0] }, layout.rawValue)
                XCTAssertEqual(store.space.activeSplit?.layout, layout)
                XCTAssertEqual(store.space.activeSplit?.id, original.id)
                XCTAssertEqual(store.space.activeSplit?.anchor, original.anchor)
                XCTAssertEqual(store.selectedTab?.id, ids[0])
                XCTAssertEqual(try Workspace.load(from: state).spaces.first?.activeSplit, store.space.activeSplit)
                for _ in 1..<layout.tileCount { store.performCommand(.rotateSplits) }
                XCTAssertEqual(store.space.activeSplit, original)
            }
        }
    }

    func testSplitArrowCommandsMoveTheFocusedGridPaneWithinItsRowOrColumn() async throws {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
            defer { store.shutdown() }
            for index in 0..<4 { store.navigate("https://example.com/\(index)") }
            let ids = store.space.tabs.map(\.id)
            store.applySplit(ids, layout: .grid, focus: ids[0])
            for (command, order) in [
                (BrowserCommand.moveSplitLeft, [0, 1, 2, 3]),
                (.moveSplitRight, [1, 0, 2, 3]),
                (.moveSplitDown, [1, 3, 2, 0]),
                (.moveSplitLeft, [1, 3, 0, 2]),
                (.moveSplitUp, [0, 3, 1, 2]),
            ] {
                store.performCommand(command)
                XCTAssertEqual(store.visibleTabIDs, order.map { ids[$0] })
                XCTAssertEqual(store.space.splitLayout, .grid)
                XCTAssertEqual(store.selectedTab?.id, ids[0])
            }
        }
    }

    func testSidebarSplitIsOneItemAndSurvivesSwitchingTabsAndRestoringWorkspace() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            defer { store.shutdown() }
            store.navigate("https://example.com/pin")
            store.navigate("https://example.com/second")
            store.navigate("https://example.com/other")
            let ids = store.space.tabs.map(\.id)
            store.placeTab(ids[0], in: .pins)
            store.addTabToSplit(ids[1], beside: ids[0])
            let group = try XCTUnwrap(store.space.activeSplit)
            XCTAssertEqual(store.sidebarTabIDs, [ids[2], ids[0]])

            store.selectTab(ids[2])
            XCTAssertEqual(store.visibleTabIDs, [ids[2]])
            XCTAssertEqual(try Workspace.load(from: state).spaces[0].splits, [group])
            store.reorderSplit(group.anchor, before: ids[2], inSpace: store.space.id)
            XCTAssertEqual(store.sidebarTabIDs, [ids[0], ids[2]])

            store.selectTab(group.anchor)
            XCTAssertEqual(store.visibleTabIDs, [ids[0], ids[1]])
            store.applySplit([ids[1], ids[0]], layout: .stacked, focus: ids[1])
            XCTAssertEqual(store.space.activeSplit?.id, group.id)
            XCTAssertEqual(store.space.activeSplit?.anchor, group.anchor)
            store.dissolveSplit(group.id, inSpace: store.space.id)
            XCTAssertEqual(store.sidebarTabIDs, [ids[0], ids[1], ids[2]])
            XCTAssertEqual(store.tab(ids[0])?.pinned, true)
            try store.workspace.validate()
        }
    }

    func testUnloadedSplitDragPreviewUsesALivePageAndCleansUpOnCancel() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            var workspace = Workspace()
            let source = AvenTab(url: try XCTUnwrap(URL(string: "https://example.com/source")), pinned: true)
            let active = AvenTab(url: try XCTUnwrap(URL(string: "https://example.com/active")))
            workspace.spaces[0].tabs = [source, active]
            workspace.spaces[0].selectedTabID = active.id
            try workspace.save(to: state)
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            defer { store.shutdown() }

            store.previewSplitTab(source.id)
            let page = try XCTUnwrap(store.pages[source.id] as? TestPage)
            XCTAssertTrue(page.visible)
            XCTAssertEqual(page.url, source.url)
            XCTAssertEqual(store.selectedTab?.id, active.id)
            store.previewSplitTab(nil)
            XCTAssertNil(store.pages[source.id])
            XCTAssertEqual(engine.closed, [source.id.uuidString])

            store.previewSplitTab(source.id)
            let committed = try XCTUnwrap(store.pages[source.id])
            store.addTabToSplit(source.id)
            store.previewSplitTab(nil)
            XCTAssertTrue(store.pages[source.id] === committed)
            XCTAssertEqual(engine.closed, [source.id.uuidString])
        }
    }

    func testCrossProfileMoveDuringCreationCannotAttachTheOldPage() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine(); engine.deferred = true
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            let id = store.selectedTab!.id, oldPage = engine.page!, oldCompletion = engine.pending!
            store.addProfile(name: "Work")
            store.moveTab(id, toSpace: store.space.id)
            let replacement = store.selectedTab!.id, newPage = engine.page!, newCompletion = engine.pending!
            oldCompletion(oldPage, nil)
            newCompletion(newPage, nil)
            XCTAssertEqual(Set(store.pages.keys), [replacement])
            XCTAssertEqual(engine.closed, [id.uuidString])
        }
    }

    func testAssigningProfilesRecreatesPagesPreservesPinsAndHonorsCancellation() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            store.navigate("https://example.com/home")
            let original = store.space.id, tab = store.selectedTab!.id, page = engine.page!
            let originalProfile = store.space.profileID
            store.togglePin(tab)
            store.addFolder(name: "Dev")
            let folder = store.space.folders[0].id
            store.moveTab(tab, toFolder: folder)
            store.addSpace(name: "Other", profileID: originalProfile)
            store.navigate("https://example.org")
            let other = store.selectedTab!.id
            store.selectSpace(original)
            let profile = AvenProfile(name: "Work")
            store.workspace.profiles.append(profile)
            page.allowsClose = false
            store.assignProfile(profile.id, toSpace: original)
            XCTAssertEqual(store.space.profileID, originalProfile)
            XCTAssertEqual(store.selectedTab!.id, tab)
            XCTAssertTrue(engine.closed.isEmpty)
            page.allowsClose = true
            store.assignProfile(profile.id, toSpace: original)
            XCTAssertEqual(store.space.profileID, profile.id)
            XCTAssertNotEqual(store.selectedTab!.id, tab)
            XCTAssertEqual(store.selectedTab!.pinnedURL?.absoluteString, "https://example.com/home")
            XCTAssertEqual(store.selectedTab!.folderID, folder)
            XCTAssertEqual(engine.createdProfiles.last, profile.id.uuidString)
            XCTAssertEqual(engine.closed, [tab.uuidString])
            XCTAssertNil(store.pages[tab])
            XCTAssertNotNil(store.pages[other])
            XCTAssertEqual(store.workspace.spaces[1].profileID, originalProfile)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            let unchanged = store.workspace
            store.assignProfile(UUID(), toSpace: original)
            XCTAssertEqual(store.workspace, unchanged)
        }
    }

    func testSwitchingProfilesDuringPageCreationCannotResurrectOldProfile() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine(); engine.deferred = true
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            let oldID = store.selectedTab!.id, oldPage = engine.page!, oldCompletion = engine.pending!
            store.addProfile(name: "Work", assigningTo: store.space.id)
            let newID = store.selectedTab!.id, newPage = engine.page!, newCompletion = engine.pending!
            oldCompletion(oldPage, nil)
            newCompletion(newPage, nil)
            XCTAssertEqual(store.pages.keys.sorted(), [newID])
            XCTAssertEqual(engine.closed, [oldID.uuidString])
            XCTAssertEqual(store.workspace.spaces.count, 1)
            XCTAssertEqual(store.workspace.profiles.count, 2)
            XCTAssertEqual(engine.createdProfiles.last, store.space.profileID.uuidString)
        }
    }

    func testSpaceEditsReorderingAndFolderExportPersistWithoutChangingTheSource() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            let source = store.space.id
            store.navigate("https://example.com/home")
            store.togglePin(store.selectedTab!.id)
            store.addFolder(name: "Dev")
            store.moveTab(store.selectedTab!.id, toFolder: store.space.folders[0].id)
            store.addSpace(name: "Destination", profileID: store.space.profileID)
            let destination = store.space.id
            store.editSpace(source, name: " Research ", symbol: "🌱", themeColor: "#6276B8")
            let original = store.workspace.spaces[0]
            XCTAssertEqual(original.name, "Research")
            XCTAssertEqual(original.symbol, "🌱")
            XCTAssertEqual(original.themeColor, "#6276B8")
            XCTAssertEqual(store.space.id, destination)
            store.exportSpace(source, toSpace: destination)
            XCTAssertEqual(store.workspace.spaces[0], original)
            XCTAssertEqual(store.space.folders.first?.name, "Research")
            XCTAssertEqual(store.space.tabs.count, 1)
            XCTAssertNotEqual(store.space.tabs[0].id, original.tabs[0].id)
            XCTAssertTrue(store.space.tabs[0].pinned)
            XCTAssertEqual(store.space.tabs[0].folderID, store.space.folders[0].id)
            XCTAssertEqual(store.space.tabs[0].url, original.tabs[0].pinnedURL)
            store.moveSpace(destination, by: -1)
            XCTAssertEqual(store.workspace.spaces[0].id, destination)
            XCTAssertEqual(store.space.id, destination)
            store.addFolder(name: "Source only", inSpace: source)
            XCTAssertEqual(store.workspace.spaces[1].folders.last?.name, "Source only")
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            let unchanged = store.workspace
            store.moveSpace(destination, by: -1)
            store.exportSpace(source, toSpace: source)
            store.editSpace(source, name: "  ", symbol: "star.fill", themeColor: nil)
            store.editSpace(source, name: "Other", symbol: "star.fill", themeColor: "invalid")
            store.setSpaceTheme(source, color: "invalid")
            XCTAssertEqual(store.workspace, unchanged)
        }
    }

    @MainActor
    func testSpaceExportRefusedWriteKeepsWindowSelectionsAndLivePagesUntilRetry() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let state = directory.appendingPathComponent("state.json")
        let backup = directory.appendingPathComponent("pre-export.json")
        let engine = TestEngine()
        let primary = AvenStore(engine: engine, stateURL: state)
        defer { primary.shutdown() }
        let group = RegularWindows(primary: primary)
        let source = primary.space.id
        primary.navigate("https://example.com/home")
        let sourceTab = try XCTUnwrap(primary.selectedTab?.id)
        primary.togglePin(sourceTab)
        primary.addSpace(name: "Destination", profileID: primary.space.profileID)
        let destination = primary.space.id
        primary.navigate("https://example.org/")
        let destinationTab = try XCTUnwrap(primary.selectedTab?.id)
        primary.selectSpace(source)

        let windowID = UUID()
        let initial = primary.regularWindowState(id: windowID, frame: CGRect(x: 80, y: 60, width: 900, height: 680))
        let secondary = primary.makeRegularWindowStore(restoring: initial)
        group.add(secondary)
        group.activate(secondary)
        group.windowLayout = { selection in
            (
                [
                    secondary.regularWindowState(
                        id: windowID, frame: CGRect(x: 80, y: 60, width: 900, height: 680),
                        workspace: selection(secondary))
                ], nil, false
            )
        }
        group.saveLayout()
        let sourcePage = try XCTUnwrap(secondary.pages[sourceTab] as? TestPage)
        let destinationPage = try XCTUnwrap(secondary.pages[destinationTab])
        secondary.findPresented = true
        let stoppedFind = sourcePage.stoppedFind
        let primaryBefore = primary.workspace
        let secondaryBefore = secondary.workspace
        let diskBefore = try Data(contentsOf: state)
        try files.moveItem(at: state, to: backup)
        try files.createDirectory(at: state, withIntermediateDirectories: false)

        secondary.exportSpace(source, toSpace: destination)
        XCTAssertNotNil(secondary.error)
        XCTAssertEqual(primary.workspace, primaryBefore)
        XCTAssertEqual(secondary.workspace, secondaryBefore)
        XCTAssertTrue(secondary.findPresented)
        XCTAssertEqual(sourcePage.stoppedFind, stoppedFind)
        XCTAssertTrue(secondary.selectedPage === sourcePage)
        XCTAssertTrue(secondary.pages[destinationTab] === destinationPage)
        XCTAssertEqual(try Data(contentsOf: backup), diskBefore)

        try files.removeItem(at: state)
        try files.moveItem(at: backup, to: state)
        secondary.error = nil
        secondary.exportSpace(source, toSpace: destination)
        XCTAssertNil(secondary.error)
        XCTAssertEqual(primary.space.id, source)
        XCTAssertEqual(secondary.space.id, destination)
        XCTAssertFalse(secondary.findPresented)
        XCTAssertEqual(sourcePage.stoppedFind, stoppedFind + 1)
        XCTAssertTrue(secondary.pages[sourceTab] === sourcePage)
        XCTAssertTrue(secondary.selectedPage === destinationPage)
        XCTAssertTrue(engine.closed.isEmpty)
        let saved = try Workspace.load(from: state)
        XCTAssertEqual(saved, primary.workspace)
        XCTAssertEqual(saved.selectedSpaceID, source)
        XCTAssertEqual(saved.regularWindowStates?.first?.applying(to: saved).selectedSpaceID, destination)
        let savedDestination = try XCTUnwrap(saved.spaces.first { $0.id == destination })
        XCTAssertEqual(savedDestination.folders.map(\.name), [primary.space.name])
        XCTAssertEqual(savedDestination.tabs.count, 2)
        XCTAssertEqual(savedDestination.tabs.first?.id, destinationTab)
        XCTAssertEqual(savedDestination.tabs.last?.url.absoluteString, "https://example.com/home")
        XCTAssertEqual(savedDestination.tabs.last?.folderID, savedDestination.folders.first?.id)
        XCTAssertEqual(saved.spaces.first { $0.id == source }, primaryBefore.spaces.first { $0.id == source })
    }

    @MainActor
    func testSpaceExportPersistsSynchronousSplitPageBindingsAcrossWindows() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("state.json")
        var seed = Workspace()
        let homeProfile = seed.spaces[0].profileID
        let websiteProfile = AvenProfile(name: "Website")
        seed.profiles.append(websiteProfile)
        let source = seed.selectedSpaceID
        let sourceTab = AvenTab(url: try XCTUnwrap(URL(string: "https://source.example/")), title: "Source")
        seed.spaces[0].tabs = [sourceTab]
        seed.spaces[0].selectedTabID = sourceTab.id
        let pageURL = try XCTUnwrap(URL(string: "https://destination.example/current"))
        let destinationTab = AvenTab(url: pageURL, title: "Destination")
        let otherURL = try XCTUnwrap(URL(string: "https://destination.example/other"))
        let otherTab = AvenTab(url: otherURL, title: "Other")
        var destination = AvenSpace(name: "Destination", profileID: homeProfile)
        destination.tabs = [destinationTab, otherTab]
        destination.selectedTabID = destinationTab.id
        let paneIDs = [destinationTab.id, otherTab.id]
        destination.setSplit(paneIDs, layout: .sideBySide)
        seed.spaces.append(destination)
        seed.tabNavigation = [:]
        for pane in destination.tabs {
            seed.tabNavigation?[pane.id] = try XCTUnwrap(
                .init(snapshot: [
                    "urls": ["https://other.example/history", pane.url.absoluteString], "selectedIndex": 1,
                ]))
        }
        try seed.save(to: state)

        let engine = TestEngine()
        let primary = AvenStore(engine: engine, stateURL: state)
        defer { primary.shutdown() }
        let group = RegularWindows(primary: primary)
        let windowID = UUID()
        let frame = CGRect(x: 80, y: 60, width: 900, height: 680)
        let secondary = primary.makeRegularWindowStore(
            restoring: primary.regularWindowState(id: windowID, frame: frame))
        group.add(secondary)
        group.activate(secondary)
        group.windowLayout = { workspace in
            ([secondary.regularWindowState(id: windowID, frame: frame, workspace: workspace(secondary))], nil, false)
        }
        XCTAssertTrue(primary.setWebsiteProfile(websiteProfile.id, for: pageURL.absoluteString))
        let sourcePage = try XCTUnwrap(secondary.pages[sourceTab.id])
        let before = try Workspace.load(from: state)
        for id in paneIDs {
            XCTAssertNil(primary.pages[id])
            XCTAssertNotNil(before.tabNavigation?[id])
        }

        secondary.exportSpace(source, toSpace: destination.id)

        XCTAssertEqual(primary.space.id, source)
        XCTAssertEqual(secondary.space.id, destination.id)
        XCTAssertEqual(secondary.selectedTab?.id, destinationTab.id)
        XCTAssertEqual(secondary.visibleTabIDs, paneIDs)
        XCTAssertEqual(
            engine.createdProfiles,
            [homeProfile.uuidString, websiteProfile.id.uuidString, websiteProfile.id.uuidString])
        XCTAssertTrue(primary.pages[sourceTab.id] === sourcePage)
        XCTAssertTrue(secondary.pages[sourceTab.id] === sourcePage)
        XCTAssertTrue(engine.closed.isEmpty)
        let saved = try Workspace.load(from: state)
        XCTAssertEqual(saved.selectedSpaceID, source)
        let savedWindow = try XCTUnwrap(saved.regularWindowStates?.first?.applying(to: saved))
        XCTAssertEqual(savedWindow.selectedSpaceID, destination.id)
        XCTAssertEqual(savedWindow.spaces.last?.selectedTabID, destinationTab.id)
        XCTAssertEqual(savedWindow.spaces.last?.splitTabIDs, paneIDs)
        XCTAssertEqual(savedWindow.spaces.last?.folders.count, 1)
        for pane in destination.tabs {
            let page = try XCTUnwrap(secondary.pages[pane.id] as? TestPage)
            XCTAssertTrue(primary.pages[pane.id] === page)
            XCTAssertEqual(page.url, pane.url)
            XCTAssertNil(page.restoredNavigation)
            XCTAssertEqual(primary.tab(pane.id)?.profileID, websiteProfile.id)
            XCTAssertEqual(secondary.tab(pane.id)?.profileID, websiteProfile.id)
            XCTAssertEqual(savedWindow.spaces.last?.tabs.first { $0.id == pane.id }?.profileID, websiteProfile.id)
            XCTAssertNil(primary.workspace.tabNavigation?[pane.id])
            XCTAssertNil(secondary.workspace.tabNavigation?[pane.id])
            XCTAssertNil(saved.tabNavigation?[pane.id])
        }
    }

    func testDeletingSpacesHonorsUnloadAndKeepsProfilesAndTheLastSpace() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            let remaining = store.space.id
            store.addSpace(name: "Delete", profileID: store.space.profileID)
            store.navigate("https://example.com")
            let deleting = store.space.id, tab = store.selectedTab!.id
            engine.page!.allowsClose = false
            store.deleteSpace(deleting)
            XCTAssertEqual(store.workspace.spaces.count, 2)
            engine.page!.allowsClose = true
            store.deleteSpace(deleting)
            XCTAssertEqual(store.workspace.spaces.count, 1)
            XCTAssertEqual(store.space.id, remaining)
            XCTAssertEqual(store.workspace.profiles.count, 1)
            XCTAssertTrue(store.pages.isEmpty)
            XCTAssertEqual(engine.closed, [tab.uuidString])
            store.deleteSpace(remaining)
            XCTAssertEqual(store.workspace.spaces.count, 1)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testNewPagesFollowTheirOpenerSpaceAndRespectBackgroundOpening() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            let profile = store.space.profileID
            store.addSpace(name: "Dev", profileID: profile)
            let space = store.space.id
            store.navigate("https://example.com")
            let opener = store.selectedTab!.id.uuidString
            let background = TestPage(UUID().uuidString)
            store.didCreatePage(background, profile: profile.uuidString, opener: opener, foreground: false)
            XCTAssertEqual(store.toast?.message, "Opened tab in background")
            let notification = store.toast!
            store.didCreatePage(background, profile: profile.uuidString, opener: opener, foreground: false)
            XCTAssertEqual(store.toast?.id, notification.id)
            store.dismissToast(notification.id)
            XCTAssertEqual(store.space.id, space)
            XCTAssertEqual(store.selectedTab!.id.uuidString, opener)
            XCTAssertEqual(store.space.tabs.count, 2)
            XCTAssertTrue(store.workspace.spaces[0].tabs.isEmpty)
            let foreground = TestPage(UUID().uuidString)
            store.didCreatePage(foreground, profile: profile.uuidString, opener: opener, foreground: true)
            XCTAssertNil(store.toast)
            XCTAssertEqual(store.selectedTab!.id.uuidString, foreground.identifier)
            store.didCreatePage(foreground, profile: profile.uuidString, opener: opener, foreground: true)
            XCTAssertTrue(engine.closed.isEmpty)
            XCTAssertEqual(store.space.tabs.count, 3)
            let unowned = TestPage(UUID().uuidString)
            store.didCreatePage(unowned, profile: UUID().uuidString, opener: opener, foreground: true)
            XCTAssertEqual(engine.closed, [unowned.identifier])
            XCTAssertEqual(store.space.tabs.count, 3)
        }
    }

    func testQuitAsksPagesAndKeepsTheSessionWhenCancelled() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            engine.page!.allowsClose = false
            var allowed: Bool?
            store.confirmQuit { allowed = $0 }
            XCTAssertEqual(allowed, false)
            XCTAssertEqual(store.pages.count, 1)
            XCTAssertTrue(engine.closed.isEmpty)
            engine.page!.allowsClose = true
            store.confirmQuit { allowed = $0 }
            XCTAssertEqual(allowed, true)
        }
    }

    func testMovingTabsToFoldersPinsThemAndRemovingFoldersKeepsTabs() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: nil, stateURL: state)
            store.navigate("https://example.com")
            let tab = store.selectedTab!.id
            store.addFolder(name: " Dev ")
            let folder = store.space.folders[0].id
            store.moveTab(tab, toFolder: folder)
            store.toggleFolder(folder)
            XCTAssertTrue(store.selectedTab!.pinned)
            XCTAssertTrue(store.space.folders[0].collapsed)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            store.togglePin(tab)
            XCTAssertNil(store.selectedTab!.folderID)
            store.moveTab(tab, toFolder: folder)
            store.removeFolder(folder)
            XCTAssertTrue(store.selectedTab!.pinned)
            XCTAssertNil(store.selectedTab!.folderID)
            XCTAssertTrue(store.space.folders.isEmpty)
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
        }
    }

    func testPinResetRespectsUnloadCancellationAndThenAllowsCompleteClose() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine()
            let state = directory.appendingPathComponent("state.json")
            let store = AvenStore(engine: engine, stateURL: state)
            defer { store.shutdown() }
            store.navigate("https://example.com/home")
            let id = try XCTUnwrap(store.selectedTab).id
            engine.page!.title = "Home"; store.pageDidChange(id.uuidString)
            store.togglePin(id)
            store.addFolder(name: "Pinned pages")
            store.moveTab(id, toFolder: try XCTUnwrap(store.space.folders.first).id)
            XCTAssertFalse(store.canRemoveUnloadedPin(id))
            store.removeUnloadedPin(id)
            XCTAssertNotNil(store.pages[id])
            store.commandBarEditsCurrentTab = true
            store.navigate("https://example.com/other")
            engine.page!.title = "Other"; store.pageDidChange(id.uuidString)
            engine.page!.allowsClose = false
            store.closeTab(id)
            XCTAssertEqual(store.selectedTab?.url.path, "/other")
            XCTAssertTrue(engine.closed.isEmpty)
            engine.page!.allowsClose = true
            store.closeTab(id)
            XCTAssertNil(store.selectedTab)
            XCTAssertEqual(store.space.tabs.count, 1)
            XCTAssertTrue(store.space.tabs[0].pinned)
            XCTAssertEqual(store.space.tabs[0].url.path, "/home")
            XCTAssertEqual(store.space.tabs[0].title, "Home")
            XCTAssertTrue(store.canRemoveUnloadedPin(id))
            XCTAssertTrue(store.workspace.archivedTabs?.isEmpty ?? true)

            store.removeUnloadedPin(id)
            XCTAssertTrue(store.space.tabs.isEmpty)
            XCTAssertEqual(engine.closed, [id.uuidString])
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)

            let archived = try XCTUnwrap(store.workspace.archivedTabs?.last)
            store.restoreArchivedTab(archived.id)
            XCTAssertEqual(store.selectedTab?.url.path, "/home")
            XCTAssertEqual(store.selectedTab?.pinned, false)
            XCTAssertNil(store.selectedTab?.folderID)
        }
    }

    func testClosingAPinDuringProfileCreationDoesNotResurrectItsEnginePage() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = TestEngine(); engine.deferred = true
            let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
            store.navigate("https://example.com")
            let id = store.selectedTab!.id
            store.togglePin(id)
            XCTAssertFalse(store.canRemoveUnloadedPin(id))
            store.closeTab(id)
            engine.pending?(engine.page, nil)
            XCTAssertNil(store.pages[id])
            XCTAssertEqual(engine.closed, [id.uuidString])
            XCTAssertEqual(store.space.tabs.count, 1)
            XCTAssertTrue(store.canRemoveUnloadedPin(id))
        }
    }

    func testUnreadableSavedStateIsNotReplacedWhenNewTabsAreCreated() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("state.json")
            let original = Data("corrupt user data".utf8)
            try original.write(to: url)
            let store = AvenStore(engine: nil, stateURL: url)
            store.navigate("https://example.com")
            XCTAssertNotNil(store.error)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    @MainActor
    func testRegularWindowsMirrorTabsWithIndependentSelectionAndOneLiveHost() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let primary = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
        defer { primary.shutdown() }
        let group = RegularWindows(primary: primary)
        primary.navigate("https://first.example/")
        let first = try XCTUnwrap(primary.selectedTab?.id)
        let live = try XCTUnwrap(primary.pages[first])

        let secondary = primary.makeRegularWindowStore()
        group.add(secondary)
        XCTAssertEqual(secondary.space.tabs, primary.space.tabs)
        XCTAssertNil(secondary.selectedTab)
        group.activate(secondary)
        var closeRequests = 0
        secondary.showCommandBar()
        secondary.closeSelectedTab { closeRequests += 1 }
        XCTAssertEqual(closeRequests, 1)
        XCTAssertEqual(primary.selectedTab?.id, first)
        XCTAssertTrue(primary.pages[first] === live)
        secondary.commandBarPresented = false
        secondary.selectTab(first)
        XCTAssertTrue(secondary.pageForDisplay(first) === live)
        XCTAssertNil(primary.pageForDisplay(first))
        XCTAssertEqual(engine.createdProfiles.count, 1)

        secondary.navigate("https://second.example/")
        let second = try XCTUnwrap(secondary.selectedTab?.id)
        XCTAssertEqual(primary.space.tabs, secondary.space.tabs)
        XCTAssertEqual(primary.selectedTab?.id, first)
        XCTAssertTrue(primary.pageForDisplay(first) === live)
        XCTAssertNotNil(secondary.pageForDisplay(second))
        XCTAssertEqual(engine.createdProfiles.count, 2)

        let state = secondary.regularWindowState(id: UUID(), frame: CGRect(x: 80, y: 60, width: 900, height: 680))
        group.windowLayout = { _ in ([state], nil, false) }
        group.saveLayout()
        let saved = try Workspace.load(from: primary.workspaceURL)
        XCTAssertEqual(saved.regularWindowStates, [state])
        XCTAssertEqual(state.applying(to: saved).spaces.first?.selectedTabID, second)
        primary.togglePin(first)
        secondary.selectTab(first)
        secondary.closeTab(first)
        XCTAssertNil(primary.selectedTab)
        XCTAssertNil(primary.pages[first])
        XCTAssertNotNil(primary.tab(first))
        group.remove(secondary)
    }

    @MainActor
    func testNavigationHistoryReopensAtTheSavedPositionAndStaysOutOfExports() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("state.json")
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: path)
        let urls = ["https://first.example/", "https://second.example/", "https://third.example/"]
        store.navigate(urls[1])
        let page = try XCTUnwrap(engine.page)
        page.navigationHistory = ["urls": urls, "selectedIndex": 1]
        store.pageDidChange(page.identifier)
        let export = directory.appendingPathComponent("export.json")
        try store.workspace.save(to: export, includeSessionHistory: false)
        XCTAssertNil(try Workspace.load(from: export).tabNavigation)
        store.shutdown()

        let restarted = AvenStore(engine: engine, stateURL: path)
        defer { restarted.shutdown() }
        XCTAssertEqual(engine.page?.restoredNavigation?.0, urls)
        XCTAssertEqual(engine.page?.restoredNavigation?.1, 1)
        let tab = try XCTUnwrap(restarted.selectedTab)
        restarted.closeTab(tab.id)
        let archived = try XCTUnwrap(restarted.workspace.archivedTabs?.last)
        restarted.restoreArchivedTab(archived.id)
        XCTAssertEqual(engine.page?.restoredNavigation?.0, urls)
    }

    @MainActor
    func testReaderDisplaysPlainArticleTextAndDismissesOnNavigation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        store.navigate("https://reader.example/")
        let page = try XCTUnwrap(engine.page)
        XCTAssertFalse(store.readerAvailable)
        page.readerSnapshot = ["title": "Article", "blocks": [["text": "A paragraph.", "heading": false]]]
        page.loading = true
        store.pageDidChange(page.identifier)
        XCTAssertFalse(store.readerAvailable)
        page.loading = false
        store.pageDidChange(page.identifier)
        XCTAssertTrue(store.readerAvailable)
        let extractions = page.readerExtractions
        store.pageDidChange(page.identifier)
        store.toggleReader()
        XCTAssertEqual(page.readerExtractions, extractions)
        XCTAssertEqual(store.readerArticle?.blocks.first?.text, "A paragraph.")
        XCTAssertFalse(page.visible)
        XCTAssertTrue(store.readerAvailable)
        page.postponeReaderExtraction = true
        page.load(try XCTUnwrap(URL(string: "https://reader.example/next")))
        store.pageDidChange(page.identifier)
        XCTAssertNil(store.readerArticle)
        XCTAssertTrue(page.visible)
        XCTAssertFalse(store.readerAvailable)

        // A reload can settle at the same URL while an earlier renderer callback is outstanding.
        page.loading = true
        store.pageDidChange(page.identifier)
        page.loading = false
        store.pageDidChange(page.identifier)
        XCTAssertEqual(page.readerCallbacks.count, 2)
        try XCTUnwrap(page.readerCallbacks.first)(page.readerSnapshot)
        XCTAssertFalse(store.readerAvailable)
        try XCTUnwrap(page.readerCallbacks.last)(nil)
        XCTAssertFalse(store.readerAvailable)
    }
}
