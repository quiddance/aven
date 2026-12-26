import AvenCore
import XCTest

final class StreamingProfileTests: XCTestCase {
    private let url = URL(string: "https://www.netflix.com/watch/42")!

    func testPlaybackPromptsAreScopedToServiceAndProfileUntilQuit() {
        var prompts = PlaybackSuggestions()
        let profile = UUID()
        let host = "www.netflix.com"
        XCTAssertTrue(prompts.shouldSuggest(profile: profile, host: host))
        prompts.acknowledge(profile: profile, host: host)
        XCTAssertFalse(prompts.shouldSuggest(profile: profile, host: host))
        XCTAssertFalse(prompts.shouldSuggest(profile: profile, host: "netflix.com"))
        XCTAssertTrue(prompts.shouldSuggest(profile: UUID(), host: host))
        XCTAssertTrue(prompts.shouldSuggest(profile: profile, host: "www.hulu.com"))
        XCTAssertTrue(PlaybackSuggestions().shouldSuggest(profile: profile, host: host))
    }

    func testAutomaticSuggestionsRequireKnownHostAndPlayerPath() throws {
        let rules = StreamingRules()
        for address in [
            "https://x.com/home", "https://x.com/watch/42", "https://x.com/user/status/123/video/1",
            "https://www.youtube.com/watch?v=42", "https://example.org/player/42",
            "https://www.netflix.com/browse", "https://www.netflix.com/watch/",
            "https://www.netflix.com/login?next=/watch/42", "https://www.netflix.com/account/watch/42",
            "https://www.netflix.com/#/watch/42", "https://www.netflix.com/watchlist/42",
            "https://www.netflix.com.evil.test/watch/42", "http://www.netflix.com/watch/42",
        ] {
            XCTAssertNil(rules.suggestion(for: try XCTUnwrap(URL(string: address)), playing: false), address)
        }
        for address in [
            "https://www.netflix.com/watch/42?start=0", "https://www.hulu.com/watch/42",
            "https://www.disneyplus.com/en-us/play/42", "https://play.max.com/video/watch/42",
        ] {
            let page = try XCTUnwrap(URL(string: address))
            XCTAssertEqual(rules.suggestion(for: page, playing: false), page.host)
            XCTAssertNil(rules.suggestion(for: page, playing: true))
        }
    }

    func testRulesAreExactAndSuggestionsAreNeverAutomatic() {
        var rules = StreamingRules()
        XCTAssertEqual(rules.engine(for: url), .chromium)
        XCTAssertEqual(rules.suggestion(for: url, playing: false), "www.netflix.com")
        XCTAssertEqual(
            rules.suggestion(for: URL(string: "https://netflix.com/watch/42")!, playing: false), "netflix.com")
        XCTAssertNil(rules.suggestion(for: URL(string: "https://other.netflix.com")!, playing: false))
        let other = URL(string: "https://video.example/watch")!
        XCTAssertNil(rules.suggestion(for: other, playing: false))
        XCTAssertNil(rules.suggestion(for: other, playing: true))
        rules.suggestPlayback = false
        XCTAssertNil(rules.suggestion(for: other, playing: true))
        XCTAssertNil(rules.suggestion(for: url, playing: false))
        XCTAssertTrue(rules.add(" HTTPS://WWW.Netflix.com/ "))
        XCTAssertFalse(rules.add("www.netflix.com"))
        XCTAssertEqual(rules.engine(for: url), .webKit)
        for address in [
            "http://www.netflix.com", "https://www.netflix.com.evil.example", "https://www.netflix.com:8443",
            "https://www.netflix.com@evil.example", "https://evil@www.netflix.com", "https://sub.www.netflix.com",
            "https://www.netflix.com.", "file:///www.netflix.com", "https://netflix.com",
        ] {
            XCTAssertEqual(rules.engine(for: URL(string: address)!), .chromium, address)
        }
        rules.remove("www.netflix.com")
        XCTAssertEqual(rules.engine(for: url), .chromium)
    }

    func testHBOSignInOnlyExtendsExistingPlaybackNavigation() throws {
        var rules = StreamingRules()
        XCTAssertTrue(rules.add("www.hbomax.com"))
        let home = try XCTUnwrap(URL(string: "https://www.hbomax.com/home"))
        let login = try XCTUnwrap(URL(string: "https://auth.hbomax.com/login"))
        XCTAssertTrue(StreamingRules.allowsNavigation(from: "www.hbomax.com", to: login))
        XCTAssertTrue(StreamingRules.allowsNavigation(from: "auth.hbomax.com", to: home))
        XCTAssertTrue(StreamingRules.allowsNavigation(from: "hbomax.com", to: login))
        XCTAssertEqual(rules.engine(for: login), .chromium)
        XCTAssertNil(rules.suggestion(for: login, playing: false))
        XCTAssertFalse(StreamingRules.allowsNavigation(from: "other.hbomax.com", to: login))
        XCTAssertFalse(StreamingRules.allowsNavigation(from: "www.netflix.com", to: login))
        for address in [
            "https://other.hbomax.com/", "https://auth.hbomax.com.example.org/",
            "https://auth.hbomax.com@other.example/", "https://user@auth.hbomax.com/",
            "https://auth.hbomax.com:8443/", "http://auth.hbomax.com/", "https://auth.hbomax.com./",
            "https://www.netflix.com/", "https://other.example/?next=https://auth.hbomax.com/",
        ] {
            let destination = try XCTUnwrap(URL(string: address))
            XCTAssertFalse(StreamingRules.allowsNavigation(from: "www.hbomax.com", to: destination), address)
        }
    }

    func testRejectAmbiguousRules() {
        for text in [
            "", "http://host.example", "https://host.example:8000", "https://user:pass@host.example",
            "host.example/path", "host.example#fragment", "host.example?q=private", "a..example",
            "*.example.com", "localhost", "127.0.0.1", "chromewebstore.google.com", "my site.example",
            "chrome://settings", "a.example.", "https://a.example%2Fother",
        ] {
            XCTAssertNil(StreamingRules.parse(text), text)
        }
    }

    func testDurableLocalReplicasAreIsolatedAndRecreatedAfterRemoval() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let profile = UUID(), other = UUID()
        var local = try LocalEngineProfiles.read(file)
        let replica = local.prepare(profile, engine: .webKit)
        XCTAssertNotEqual(replica, profile)
        XCTAssertNotEqual(replica, local.prepare(other, engine: .webKit))
        var rules = local.rules(profile)
        rules.add("www.netflix.com")
        local.setRules(rules, for: profile)
        try local.write(file)
        var restored = try LocalEngineProfiles.read(file)
        XCTAssertEqual(restored.prepare(profile, engine: .webKit), replica)
        XCTAssertEqual(restored.rules(profile).engine(for: url), .webKit)
        XCTAssertEqual(restored.rules(other).engine(for: url), .chromium)
        restored.forget(profile)
        XCTAssertNotEqual(restored.prepare(profile, engine: .webKit), replica)
        try Data("{}".utf8).write(to: file)
        XCTAssertThrowsError(try LocalEngineProfiles.read(file))
    }

    func testWorkspaceOwnsRoutingBoundaries() {
        var workspace = Workspace()
        let profile = workspace.spaces[0].profileID
        let tab = AvenTab(url: url)
        workspace.spaces[0].tabs = [tab]
        func allows(_ isPrivate: Bool = false, direct: Bool = true) -> Bool {
            workspace.allowsStreaming(tab: tab.id, profile: profile, url: url, isPrivate: isPrivate, direct: direct)
        }
        XCTAssertTrue(allows())
        XCTAssertFalse(allows(true))
        XCTAssertFalse(allows(direct: false))
        workspace.spaces[0].tabs[0].pinned = true
        XCTAssertTrue(allows())
        workspace.spaces[0].tabs[0].essential = true
        XCTAssertTrue(allows())
        XCTAssertFalse(allows(true))
        XCTAssertFalse(allows(direct: false))
        workspace.spaces[0].tabs[0].keepsSourceProfile = true
        XCTAssertFalse(allows())
        workspace.spaces[0].tabs[0].keepsSourceProfile = nil
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        XCTAssertTrue(workspace.setWebsiteProfile(other.id, for: "www.netflix.com", isPrivate: false))
        XCTAssertFalse(allows())
        workspace.websiteProfiles = nil
        workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertFalse(allows())
    }
}
