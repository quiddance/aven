import AvenBridge
import AvenCore
import WebKit
import XCTest
@testable import AvenKit

@MainActor
final class StreamingPageTests: XCTestCase {
    private let address = URL(string: "https://video.example.invalid/watch")!

    func testWebKitStoreIsSharedAcrossRepeatedPlaybackAndSeparatedByProfile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        let profiles = store.localProfiles
        profiles.makeStore = { _ in .nonPersistent() }
        let original = try XCTUnwrap(profiles.dataStore(profile))
        XCTAssertTrue(profiles.existingStore(profile) === original)
        XCTAssertFalse(try XCTUnwrap(profiles.dataStore(UUID())) === original)
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        for _ in 0..<2 {
            store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
            let page = try XCTUnwrap(store.pages[id] as? StreamingPage)
            let view = try XCTUnwrap(page.nativeView as? WKWebView)
            XCTAssertTrue(view.configuration.websiteDataStore === original)
            XCTAssertEqual(store.playbackCoverage(id), .empty)
            store.returnToChromium(id)
            XCTAssertNil(store.playbackCoverage(id))
            XCTAssertNil(page.entryURL)
        }
    }

    func testHBOLoginAndReturnStayInOneWebKitPage() async throws {
        try await checkHBOSignIn(reassigning: "www.hbomax.com")
    }

    func testHBOSignInReassignmentDuringPendingReturnRetiresPage() async throws {
        try await checkHBOSignIn(reassigning: "auth.hbomax.com")
    }

    private func checkHBOSignIn(reassigning host: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        // Hold the initial load so only local HTML reaches the nonpersistent view.
        engine.replica.delay = true
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        let profile = store.space.profileID
        let home = try XCTUnwrap(URL(string: "https://www.hbomax.com/home"))
        let login = try XCTUnwrap(URL(string: "https://auth.hbomax.com/login"))
        store.openTab(home, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        let page = try XCTUnwrap(store.pages[id] as? StreamingPage)
        page.stop()
        let web = try XCTUnwrap(page.nativeView as? WKWebView)
        let session = try XCTUnwrap(page.session)
        func loadFixture(_ title: String, at url: URL) async throws {
            web.loadHTMLString("<!doctype html><title>\(title)</title>", baseURL: url)
            for _ in 0..<150 where web.isLoading || web.title != title {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(web.title, title)
            XCTAssertEqual(page.committedURL, url)
            XCTAssertNil(page.failure)
            XCTAssertTrue(store.pages[id] === page)
            XCTAssertTrue(page.session === session)
            XCTAssertEqual(store.profile(forTab: id), profile)
            XCTAssertEqual(store.playbackOriginal(id), url == login ? home : nil)
            XCTAssertEqual(page.profileDocument.isEmpty, url == login)
        }
        try await loadFixture("Home", at: home)
        try await loadFixture("Sign in", at: login)
        try await loadFixture("Signed in", at: home)
        XCTAssertEqual(store.playbackHost(id), "www.hbomax.com")
        XCTAssertFalse(store.automaticPlayback(id, profile: profile, url: login))
        let other = try XCTUnwrap(store.createProfile("Other"))
        XCTAssertTrue(store.setWebsiteProfile(other, for: "auth.hbomax.com"))
        XCTAssertFalse(page.allows?(login) == true)
        XCTAssertTrue(page.allows?(home) == true)
        XCTAssertTrue(store.setWebsiteProfile(nil, for: "auth.hbomax.com"))
        try await loadFixture("Sign in again", at: login)
        if host == "auth.hbomax.com" {
            page.load(home)
            XCTAssertEqual(page.url, home)
            XCTAssertEqual(page.committedURL, login)
        }
        XCTAssertTrue(store.setWebsiteProfile(other, for: host))
        XCTAssertNil(page.session)
        XCTAssertNil(store.playbackHost(id))
        XCTAssertTrue(store.setWebsiteProfile(nil, for: host))
        XCTAssertFalse(store.pages[id] === page)
    }

    func testOriginalDestinationSurvivesSignInRedirectOnEssential() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: PlaybackTestEngine(), stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        let profile = store.space.profileID
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(id, in: .essentials))
        XCTAssertNotNil(store.protectionPage)
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        XCTAssertNil(store.protectionPage)
        XCTAssertNil(store.playbackOriginal(id))
        let login = URL(string: "https://video.example.invalid/login")!
        store.workspace.prepareNavigation(tab: id, url: login, binding: nil, updatesURL: true, visitedAt: Date())
        XCTAssertEqual(store.playbackOriginal(id), address)
        store.reopenPlaybackOriginal(id, url: login)
        XCTAssertNotNil(store.playbackHost(id))
        store.reopenPlaybackOriginal(id, url: address)
        XCTAssertNotNil(store.protectionPage)
        XCTAssertNil(store.playbackHost(id))
        XCTAssertEqual(store.selectedPage?.url, address)
        XCTAssertEqual(store.profile(forTab: id), profile)
        XCTAssertTrue(store.tab(id)?.isEssential == true)
    }

    func testUserChoiceStaysOnTabAndCanReturnToChromium() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        let original = try XCTUnwrap(engine.page)
        original.mediaKind = .video
        store.pageDidChange(original.identifier)
        XCTAssertEqual(store.playbackOption(id)?.url, address)
        XCTAssertEqual(store.playbackOption(id)?.suggested, false)
        XCTAssertTrue(store.canSwitch(try XCTUnwrap(store.playbackOption(id))))
        original.allowsClose = false
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        XCTAssertTrue(store.pages[id] === original)
        original.allowsClose = true
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        let page = try XCTUnwrap(store.pages[id] as? StreamingPage)
        XCTAssertEqual(page.profile, profile)
        XCTAssertEqual(page.host, "video.example.invalid")
        XCTAssertTrue(engine.closed.contains(original.identifier))
        XCTAssertFalse(try XCTUnwrap(page.nativeView as? WKWebView).configuration.websiteDataStore.isPersistent)
        XCTAssertEqual(store.selectedTab?.id, id)
        XCTAssertTrue(page.allows?(address) == true)
        XCTAssertFalse(page.allows?(URL(string: "https://other.invalid/")!) == true)
        store.returnToChromium(id)
        XCTAssertTrue(store.pages[id] is TestPage)
        XCTAssertEqual(engine.page?.url, address)
        XCTAssertEqual(store.profile(forTab: id), profile)
        XCTAssertNil(page.changed)
        XCTAssertNil((page.nativeView as? WKWebView)?.navigationDelegate)
        XCTAssertTrue(engine.importedCookies.isEmpty)
    }

    func testFeedVideoKeepsManualSwitchAndKnownPlayerDoesNotNagAcrossTabs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.openTab(try XCTUnwrap(URL(string: "https://x.com/home")), profileID: nil)
        let feed = try XCTUnwrap(engine.page)
        feed.mediaKind = .video
        for playing in [false, true, false] {
            feed.mediaPlaying = playing
            store.pageDidChange(feed.identifier)
            let option = try XCTUnwrap(store.playbackOption(try XCTUnwrap(store.selectedTab?.id)))
            XCTAssertFalse(option.suggested)
            XCTAssertTrue(store.canSwitch(option))
        }
        let player = try XCTUnwrap(URL(string: "https://www.netflix.com/watch/42"))
        store.openTab(player, profileID: nil)
        let offered = try XCTUnwrap(store.playbackOption(try XCTUnwrap(store.selectedTab?.id)))
        XCTAssertTrue(offered.suggested)
        store.acknowledgePlayback(offered)
        XCTAssertTrue(store.canSwitch(offered))
        store.openTab(try XCTUnwrap(URL(string: "https://www.netflix.com/watch/43")), profileID: nil)
        let next = try XCTUnwrap(store.playbackOption(try XCTUnwrap(store.selectedTab?.id)))
        XCTAssertNotEqual(offered.tab, next.tab)
        XCTAssertFalse(next.suggested)
        XCTAssertTrue(store.canSwitch(next))

        store.openTab(try XCTUnwrap(URL(string: "https://www.hulu.com/watch/42")), profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        let working = try XCTUnwrap(engine.page)
        let manual = try XCTUnwrap(store.playbackOption(id))
        var automatic = manual
        automatic.automaticPrompt = true
        XCTAssertTrue(store.canSwitch(automatic))
        working.mediaKind = .video
        working.mediaPlaying = true
        store.pageDidChange(working.identifier)
        XCTAssertFalse(store.canSwitch(automatic))
        XCTAssertTrue(store.canSwitch(manual))
        working.mediaPlaying = false
        store.pageDidChange(working.identifier)
        let paused = try XCTUnwrap(store.playbackOption(id))
        XCTAssertFalse(paused.suggested)
        XCTAssertTrue(store.canSwitch(paused))
    }

    func testCommittedBackgroundVideoSuppressesOfferBeforeLoadFinishes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.openTab(try XCTUnwrap(URL(string: "https://www.netflix.com/watch/42")), profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        let player = try XCTUnwrap(engine.page)
        store.openTab(address, profileID: nil)
        XCTAssertNotEqual(id, store.selectedTab?.id)
        player.mediaKind = .video
        player.mediaPlaying = true
        player.loading = true
        player.provisional = true
        store.pageDidChange(player.identifier)
        XCTAssertTrue(store.playbackSuggestions.shouldSuggest(profile: store.space.profileID, host: "www.netflix.com"))
        player.provisional = false
        store.pageDidChange(player.identifier)
        player.mediaPlaying = false
        player.loading = false
        store.pageDidChange(player.identifier)
        store.selectTab(id)
        let option = try XCTUnwrap(store.playbackOption(id))
        XCTAssertFalse(option.suggested)
        XCTAssertTrue(store.canSwitch(option))
    }

    func testNetflixHasManualActionAfterRuleChangeAndDuringLoading() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://www.netflix.com/watch/42"))
        store.openTab(url, profileID: nil)
        let tab = try XCTUnwrap(store.selectedTab?.id)
        let page = try XCTUnwrap(engine.page)
        let profile = store.space.profileID
        XCTAssertEqual(store.playbackOption(tab)?.suggested, true)
        var rules = StreamingRules()
        XCTAssertTrue(rules.add("www.netflix.com"))
        store.localProfiles.set(rules, for: profile)
        XCTAssertEqual(store.playbackOption(tab)?.suggested, true)
        rules.suggestPlayback = false
        store.localProfiles.set(rules, for: profile)
        XCTAssertEqual(store.playbackOption(tab)?.suggested, false)
        page.loading = true
        page.provisional = true
        store.pageDidChange(page.identifier)
        XCTAssertEqual(store.playbackOption(tab)?.restriction, .loading)
        store.tryPlayback(try XCTUnwrap(store.playbackOption(tab)))
        XCTAssertTrue(store.pages[tab] === page)
        page.loading = false
        page.provisional = false
        store.pageDidChange(page.identifier)
        XCTAssertNil(try XCTUnwrap(store.playbackOption(tab)).restriction)
        store.spaceVPN.setSettings(SpaceVPNSettings(enabled: true), for: store.space.id)
        XCTAssertEqual(store.playbackOption(tab)?.restriction, .network(.blocked(.missingConnection, store.space.id)))
        store.tryPlayback(try XCTUnwrap(store.playbackOption(tab)))
        XCTAssertTrue(store.pages[tab] === page)
    }

    func testEssentialKeepsItsPinAcrossManualAndAutomaticPlayback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        let profile = store.space.profileID
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(id, in: .essentials))
        store.renameTab(id, name: "My shows")
        let option = try XCTUnwrap(store.playbackOption(id))
        XCTAssertNil(option.restriction)
        store.tryPlayback(option)
        XCTAssertEqual(store.playbackHost(id), "video.example.invalid")
        store.returnToChromium(id)
        XCTAssertTrue(store.pages[id] is TestPage)
        var rules = StreamingRules()
        XCTAssertTrue(rules.add("video.example.invalid"))
        store.localProfiles.set(rules, for: profile)
        store.returnToPinnedURL(id)
        XCTAssertEqual(store.playbackHost(id), "video.example.invalid")
        let essential = try XCTUnwrap(store.selectedTab)
        XCTAssertEqual(essential.id, id)
        XCTAssertEqual(essential.displayTitle, "My shows")
        XCTAssertTrue(essential.isEssential && essential.pinned)
        XCTAssertEqual(essential.pinnedURL, address)
        XCTAssertEqual(store.profile(forTab: id), profile)
        store.commandBarEditsCurrentTab = true
        store.navigate("https://another.example.invalid")
        XCTAssertNotEqual(store.selectedTab?.id, id)
        XCTAssertEqual(store.playbackHost(id), "video.example.invalid")
    }

    func testRestoredDirectFallbackSupportsAnEssentialUntilAConnectionStarts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let workspace = Workspace()
        try workspace.save(to: file)
        let space = workspace.selectedSpaceID
        let connection = VPNConnection(name: "Test", gateway: "https://vpn.invalid")
        var config = VPNConfiguration()
        config.connections = [connection]
        config.spaces[space] = SpaceVPNSettings(
            enabled: true, connectionID: connection.id, disconnectedTraffic: .allowDirect)
        try VPNConfigurationFile(url: root.appendingPathComponent("vpn.json")).save(config)
        let engine = RoutedPlaybackEngine()
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown() }
        store.spaceVPN.helperFactory = { _, _, _ in throw VPNHelperFailure.unavailable }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(id, in: .essentials))
        XCTAssertEqual(store.spaceVPN.status(for: space), .directFallback)
        let option = try XCTUnwrap(store.playbackOption(id))
        XCTAssertNil(option.restriction)
        store.tryPlayback(option)
        let playback = try XCTUnwrap(store.pages[id] as? StreamingPage)
        store.spaceVPN.connect(space)
        XCTAssertNil(playback.changed)
        XCTAssertNil(store.playbackHost(id))
        XCTAssertEqual(store.spaceVPN.webKitRestriction(profile: store.space.profileID, space: space), .changing(space))
        XCTAssertEqual(store.tab(id)?.isEssential, true)
        store.tryPlayback(option)
        XCTAssertNil(store.playbackHost(id))
    }

    func testSleepingDefersReopeningAnEssentialUntilNetworkPolicyIsRechecked() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        var rules = StreamingRules()
        XCTAssertTrue(rules.add("video.example.invalid"))
        store.localProfiles.set(rules, for: store.space.profileID)
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(id, in: .essentials))
        let original = try XCTUnwrap(store.pages[id] as? StreamingPage)
        engine.replica.delay = true
        store.returnToChromium(id)
        XCTAssertNotNil(engine.replica.pending)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        for _ in 0..<20 where store.pages[id] != nil { await Task.yield() }
        XCTAssertNil(original.changed)
        // Other observers may refresh visible pages before the network wake callback.
        store.refreshWindowPages()
        XCTAssertNil(store.pages[id])
        XCTAssertTrue(engine.createdProfiles.isEmpty)
        engine.replica.delay = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        for _ in 0..<20 where store.pages[id] == nil { await Task.yield() }
        XCTAssertEqual(store.playbackHost(id), "video.example.invalid")
        XCTAssertTrue(store.pages[id] !== original)
        XCTAssertTrue(store.tab(id)?.isEssential == true)
    }

    func testWakeResumesPermittedProfileObserversAfterReturningToChromium() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        let key = String(repeating: "b", count: 64)
        engine.replica.chromium[key] = "fixture"
        engine.replica.webKit[key] = "fixture"
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        store.returnToChromium(id)
        XCTAssertTrue(store.pages[id] is TestPage)
        XCTAssertEqual(store.localProfiles.linkedSites(store.space.profileID), ["video.example.invalid"])
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        for _ in 0..<100 where !engine.replica.invalidated { await Task.yield() }
        XCTAssertTrue(engine.replica.invalidated)
        engine.replica.changed = nil
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        for _ in 0..<100 where engine.replica.changed == nil { await Task.yield() }
        XCTAssertNotNil(engine.replica.changed)
        XCTAssertTrue(store.pages[id] is TestPage)
    }

    func testManualPlaybackWorksWithoutDetectionOrSuggestion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        store.openTab(address, profileID: nil)
        let tab = try XCTUnwrap(store.selectedTab?.id)
        let option = try XCTUnwrap(store.playbackOption(tab))
        XCTAssertFalse(option.suggested)
        XCTAssertNil(option.restriction)
        store.tryPlayback(option)
        XCTAssertEqual(store.playbackHost(tab), "video.example.invalid")
        XCTAssertNil(store.playbackOption(tab))
    }

    func testAutomaticOpeningAndStalePrompt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        store.openTab(address, profileID: nil)
        let first = try XCTUnwrap(store.selectedTab?.id)
        let original = try XCTUnwrap(engine.page)
        original.mediaKind = .video
        store.pageDidChange(original.identifier)
        let beforeReload = try XCTUnwrap(store.playbackOption(first))
        original.profileDocument = "replacement"
        store.tryPlayback(beforeReload)
        XCTAssertTrue(store.pages[first] === original)
        let beforeNavigation = try XCTUnwrap(store.playbackOption(first))
        original.url = URL(string: "https://other.invalid")
        store.tryPlayback(beforeNavigation)
        XCTAssertTrue(store.pages[first] === original)
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        store.localProfiles.set(rules, for: profile)
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertNotEqual(first, id)
        XCTAssertEqual(store.playbackHost(id), "video.example.invalid")
        XCTAssertEqual(store.profile(forTab: id), profile)
        store.returnToChromium(id)
        XCTAssertTrue(store.pages[id] is TestPage)
        XCTAssertEqual(engine.page?.url, address)
    }
}

extension StreamingPageTests {
    func testExistingTabRoutingAndVPNRevocation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        store.localProfiles.set(rules, for: profile)
        store.openTab(URL(string: "https://other.invalid")!, profileID: nil)
        let tab = try XCTUnwrap(store.selectedTab)
        XCTAssertFalse(
            store.routeWebsiteNavigation(
                address, page: tab.id.uuidString,
                profile: profile.uuidString, canReopen: false))
        XCTAssertTrue(store.selectedPage is TestPage)
        store.commandBarEditsCurrentTab = true
        store.navigate(address.absoluteString)
        let playback = try XCTUnwrap(store.pages[tab.id] as? StreamingPage)
        XCTAssertEqual(store.selectedTab?.url, address)
        store.spaceVPN.setSettings(SpaceVPNSettings(enabled: true), for: store.space.id)
        XCTAssertNil(playback.changed)
        XCTAssertNil(store.playbackHost(tab.id))
        XCTAssertFalse(store.automaticPlayback(tab.id, profile: profile, url: address))
    }

    func testFairPlayKeyCreationInHiddenPlaybackView() async throws {
        guard ProcessInfo.processInfo.environment["AVEN_TEST_FAIRPLAY"] == "1" else {
            throw XCTSkip("Requires a macOS WebKit session with FairPlay capability.")
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let page = StreamingPage(
            id: UUID(), profile: UUID(), host: "video.example.invalid", dataStore: .nonPersistent())
        defer { page.retire() }
        let web = try XCTUnwrap(page.nativeView as? WKWebView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = web
        defer { window.contentView = nil }
        XCTAssertFalse(window.isVisible)
        page.allows = { StreamingRules.host($0) == "video.example.invalid" }
        web.loadHTMLString("<!doctype html><title>Playback capability</title>", baseURL: address)
        for _ in 0..<150 where web.isLoading || web.title == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(web.title, "Playback capability")
        let result = try await web.callAsyncJavaScript(
            """
            if (!isSecureContext || document.visibilityState !== 'hidden') return false;
            const request = navigator.requestMediaKeySystemAccess('com.apple.fps', [{
                initDataTypes: ['sinf', 'skd'],
                videoCapabilities: [{contentType: 'application/vnd.apple.mpegurl'}]
            }]);
            return await Promise.race([
                request.then(access => access.createMediaKeys()).then(keys => !!keys),
                new Promise(resolve => setTimeout(() => resolve(false), 5000))
            ]);
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true)
        XCTAssertFalse(window.isVisible)
    }
}

extension StreamingPageTests {
    func testPlaybackDataClearRetainsRulesAndIsolatesStores() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let coordinator = LocalProfiles(workspace: file)
        let first = UUID(), second = UUID()
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        coordinator.set(rules, for: first)
        let original = try XCTUnwrap(coordinator.dataStore(first)?.identifier)
        let other = try XCTUnwrap(coordinator.dataStore(second)?.identifier)
        XCTAssertNotEqual(original, other)
        let restored = LocalProfiles(workspace: file)
        XCTAssertEqual(restored.dataStore(first)?.identifier, original)
        await restored.clear(first)
        XCTAssertNil(restored.failure)
        XCTAssertFalse(restored.hasData(first))
        XCTAssertEqual(restored.rules(first), rules)
        XCTAssertEqual(restored.dataStore(second)?.identifier, other)
        await restored.clear(second)
        XCTAssertNil(restored.failure)
        XCTAssertFalse(restored.hasData(second))
    }
}

@MainActor
private final class RoutedPlaybackEngine: PlaybackTestEngine {
    var spaceNetworkCapabilities: UInt { 511 }
}

@MainActor
private final class ClosingPlaybackEngine: PlaybackTestEngine {
    var retiring: TestPage?
    override func closePage(_ identifier: String) {
        retiring = page
        super.closePage(identifier)
    }
    override func createPage(
        _ identifier: String, profile: String, completion: @escaping @Sendable (AVPage?, String?) -> Void
    ) {
        if let retiring, retiring.identifier == identifier {
            completion(retiring, nil)
        } else {
            super.createPage(identifier, profile: profile, completion: completion)
        }
    }
}

extension StreamingPageTests {
    func testReturningDuringAsynchronousChromiumCloseNeverInstallsRetiringObject() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ClosingPlaybackEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        let address = try XCTUnwrap(URL(string: "https://www.netflix.com/watch/42"))
        store.openTab(address, profileID: nil)
        let id = try XCTUnwrap(store.selectedTab?.id)
        let original = try XCTUnwrap(engine.page)
        original.mediaKind = .video
        store.pageDidChange(original.identifier)
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        XCTAssertTrue(store.pages[id] is StreamingPage)
        var rules = StreamingRules()
        rules.add("www.netflix.com")
        store.localProfiles.set(rules, for: profile)
        store.returnToChromium(id)
        XCTAssertTrue(store.selectedPage is TestPage)
        XCTAssertFalse(store.selectedPage === original)
        XCTAssertEqual(store.selectedPage?.url, address)
        XCTAssertEqual(store.selectedProfileID, profile)
        XCTAssertEqual(store.space.tabs.count, 1)
        XCTAssertNotEqual(store.selectedPage?.identifier, original.identifier)
        let replacement = try XCTUnwrap(engine.page)
        replacement.mediaKind = .video
        store.pageDidChange(replacement.identifier)
        let option = try XCTUnwrap(store.playbackOption(try XCTUnwrap(store.selectedTab?.id)))
        XCTAssertFalse(option.suggested)
        XCTAssertTrue(store.canSwitch(option))
    }

    func testBackgroundPlaybackSurvivesArchivingButStopsForSharedProfileVPN() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        let firstSpace = store.space.id
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        store.localProfiles.set(rules, for: profile)
        store.openTab(address, profileID: nil)
        let first = try XCTUnwrap(store.selectedTab?.id)
        let page = try XCTUnwrap(store.pages[first] as? StreamingPage)
        store.openTab(URL(string: "https://other.invalid")!, profileID: nil)
        store.archiveInactiveTabs(now: Date().addingTimeInterval(86400 * 3))
        XCTAssertTrue(store.pages[first] === page)
        store.clearTabs(inSpace: firstSpace)
        XCTAssertTrue(store.pages[first] === page)
        store.addSpace(name: "VPN", profileID: profile)
        XCTAssertNotEqual(store.space.id, firstSpace)
        store.spaceVPN.setSettings(SpaceVPNSettings(enabled: true), for: store.space.id)
        XCTAssertNil(page.changed)
        XCTAssertFalse(store.automaticPlayback(first, profile: profile, url: address))
    }
}

extension StreamingPageTests {
    func testWebInitiatedNavigationKeepsChromiumInitiatorAcrossWebsiteProfileRule() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = PlaybackTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let source = store.space.profileID
        let work = try XCTUnwrap(store.createProfile("Work"))
        var rules = StreamingRules()
        rules.add("video.example.invalid")
        store.localProfiles.set(rules, for: source)
        store.localProfiles.set(rules, for: work)
        store.openTab(URL(string: "https://other.invalid")!, profileID: nil)
        let first = try XCTUnwrap(store.selectedPage)
        XCTAssertFalse(
            store.routeWebsiteNavigation(
                address, page: first.identifier, profile: source.uuidString,
                canReopen: true))
        XCTAssertTrue(store.setWebsiteProfile(work, for: "video.example.invalid"))
        XCTAssertTrue(
            store.routeWebsiteNavigation(
                address, page: first.identifier, profile: source.uuidString,
                canReopen: true))
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertEqual(store.selectedProfileID, work)
        XCTAssertEqual((store.selectedPage as? TestPage)?.loadedWebLink, true)
        XCTAssertFalse(store.localProfiles.hasData(work))
    }
}

extension StreamingPageTests {
    func testWebKitProfileFillWithSyntheticFocusAndRealFormElements() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let page = StreamingPage(
            id: UUID(), profile: UUID(), host: "video.example.invalid", dataStore: .nonPersistent())
        defer { page.retire() }
        let web = try XCTUnwrap(page.nativeView as? WKWebView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = web
        defer { window.contentView = nil }
        page.allows = { StreamingRules.host($0) == "video.example.invalid" }
        web.loadHTMLString(
            """
            <!doctype html><title>Test form</title><form action="/login">
            <input autocomplete="username"><input type="password" autocomplete="current-password">
            <input autocomplete="postal-code"></form>
            """, baseURL: address)
        for _ in 0..<150 where web.isLoading || web.title == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(web.title, "Test form")
        // The hidden window has no real focus. Supply a controlled active element only to the fixture.
        let result = try await web.callAsyncJavaScript(
            """
            const form = document.forms[0];
            const [user, pass, postal] = form.elements;
            const run = (document, values, expected, automatic = false) => {
                \(StreamingPage.fillScript)
            };
            const focus = {activeElement: pass, hidden: false};
            const origin = 'https://video.example.invalid';
            if (run(document, login, origin) || run(focus, login, 'https://other.invalid')) return false;
            form.action = 'https://other.invalid';
            if (run(focus, login, origin) || pass.value || user.value) return false;
            form.action = '/login';
            pass.autocomplete = 'new-password';
            if (run(focus, login, origin)) return false;
            pass.autocomplete = 'current-password';
            if (!run(focus, login, origin) || pass.value !== login.password || user.value !== login.username) return false;
            if (run(focus, login, origin)) return false;
            if (!run({activeElement:postal, hidden:false}, {'postal-code':'1234'}, origin) || postal.value !== '1234') return false;
            let submissions = 0;
            const button = document.createElement('button');
            button.name = 'intent';
            button.value = 'login';
            button.textContent = 'Sign in';
            form.append(button);
            form.addEventListener('submit', e => { e.preventDefault(); submissions += e.submitter === button ? 1 : 99; });
            form.method = 'post';
            postal.remove();
            focus.hasFocus = () => true;
            user.value = pass.value = '';
            if (!run(focus, login, origin) || submissions !== 0) return false;
            user.value = pass.value = '';
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            user.value = pass.value = '';
            button.disabled = true;
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            button.disabled = false;
            user.value = pass.value = '';
            button.setAttribute('formaction', '/other');
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            button.removeAttribute('formaction');
            user.value = pass.value = '';
            const extra = button.cloneNode(true);
            form.append(extra);
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            extra.remove();
            user.value = pass.value = '';
            const base = document.createElement('base');
            base.target = '_blank';
            document.head.append(base);
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            base.remove();
            user.value = pass.value = '';
            pass.addEventListener('input', () => { form.action = '/changed'; }, {once: true});
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            user.value = pass.value = '';
            form.method = 'get';
            if (!run(focus, login, origin, true) || submissions !== 1) return false;
            form.method = 'post';
            form.innerHTML = '<input autocomplete="cc-number"><input autocomplete="cc-exp"><input autocomplete="cc-csc">';
            const [number, expiry, security] = form.elements;
            const card = {'cc-number':'4242424242424242','cc-exp':'11/99'};
            if (run({activeElement:security,hidden:false},card,origin)) return false;
            const paymentFocus = {activeElement:number,hidden:false};
            form.action = 'https://other.invalid/pay';
            if (run(paymentFocus, card, origin)) return false;
            form.action = '/checkout';
            return run(paymentFocus,card,origin,true) && number.value === card['cc-number'] &&
                expiry.value === card['cc-exp'] && security.value === '' && submissions === 1;
            """, arguments: ["login": ["username": "test", "password": "fixture-only"]], in: nil,
            contentWorld: .defaultClient)
        XCTAssertEqual(result as? Bool, true)
        XCTAssertFalse(window.isVisible)
    }
}
