import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private actor FixtureFeed {
    private(set) var calls = 0

    func fetch(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.absoluteString == "https://news.example/feed",
            request.value(forHTTPHeaderField: "Authorization") == nil,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { throw LiveFolderAPIError.invalid }
        calls += 1
        let xml = """
            <rss><channel><item><title>Article \(calls)</title><link>/story/\(calls)</link></item></channel></rss>
            """
        return (Data(xml.utf8), response)
    }
}

final class DesktopLiveFolderTests: XCTestCase {
    private let first = String(repeating: "a", count: 64)
    private let second = String(repeating: "b", count: 64)

    private func fixture() throws -> DesktopWorkspace {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        _ = try XCTUnwrap(workspace.addSpace(name: "Second", profileID: profile, isPrivate: false))
        let other = try XCTUnwrap(workspace.addProfile(name: "Other", icon: nil, isPrivate: false))
        _ = try XCTUnwrap(workspace.addSpace(name: "Other", profileID: other.id, isPrivate: false))
        workspace.spaces[1].tabs = [AvenTab(url: try XCTUnwrap(URL(string: "https://gitlab.com/dashboard/issues")))]
        try JSONEncoder().encode(workspace).write(to: url)
        return try DesktopWorkspace(path: url.path)
    }

    private func request(_ op: String, _ owner: DesktopWorkspace, space index: Int = 0, source: LiveFolderSource? = nil)
        throws -> IntegrationData
    {
        let space = try XCTUnwrap(owner.snapshot?.spaces[index])
        var input: IntegrationData = [
            "op": op, "space": space.id.uuidString, "profile": space.profileID.uuidString,
            "service": source?.service.rawValue ?? "GitLab",
        ]
        if let source {
            input["id"] = source.connectionID.uuidString
            input["revision"] = source.revision.uuidString
        }
        return input
    }

    private func website(_ owner: DesktopWorkspace, authored: Bool = false) throws -> LiveFolderSource {
        var input = try request("liveSave", owner)
        input["session"] = true
        input["url"] = "https://gitlab.com"
        input["issues"] = true
        input["assigned"] = true
        input["authored"] = authored
        _ = try owner.integrations.perform(input, owner: owner)
        return try XCTUnwrap(owner.snapshot?.spaces[0].folders.first?.live)
    }

    private func result(_ job: IntegrationData, account: String, signedOut: Bool = false, open: [UUID]? = nil)
        -> IntegrationData
    {
        let snapshot: IntegrationData = [
            "url": job.string("url"), "title": "Issues", "signedIn": !signedOut, "signedOut": signedOut,
            "account": account,
            "items": [["url": "https://gitlab.com/group/project/-/issues/1", "title": "Issue", "detail": ""]],
        ]
        var reply: IntegrationData = ["op": "result", "ticket": job.string("ticket"), "snapshot": snapshot]
        if let open { reply["open"] = open.map(\.uuidString) }
        return reply
    }

    private func poll(_ owner: DesktopWorkspace, with tab: AvenTab? = nil) throws -> IntegrationData {
        var input: IntegrationData = ["op": "poll"]
        if let tab {
            let profile = try XCTUnwrap(owner.snapshot?.profiles[0].id)
            input["pages"] = [["id": tab.id.uuidString, "profile": profile.uuidString, "url": tab.url.absoluteString]]
        }
        return try owner.integrations.perform(input, owner: owner)
    }

    private func live(_ owner: DesktopWorkspace, _ index: Int) throws -> AvenTab {
        try XCTUnwrap(owner.snapshot?.spaces[index].tabs.first { $0.liveItem != nil })
    }

    func testAccountChangeAndSignOutAcrossSpacesPreserveOnlyMountedPages() throws {
        let owner = try fixture()
        let api = owner.integrations
        let source = try website(owner)
        XCTAssertThrowsError(try api.perform(request("addExisting", owner, space: 2, source: source), owner: owner))
        _ = try api.perform(request("addExisting", owner, space: 1, source: source), owner: owner)
        _ = try api.perform(result(poll(owner), account: first), owner: owner)
        let primary = try live(owner, 0)
        let peer = try live(owner, 1)
        let saved = try XCTUnwrap(owner.snapshot?.spaces[0].folders.first?.live)
        XCTAssertEqual(saved.sessionIdentity, first)
        let refresh = try request("refresh", owner, source: saved)
        _ = try api.perform(refresh, owner: owner)
        _ = try api.perform(result(poll(owner), account: "incomplete"), owner: owner)
        XCTAssertEqual(try live(owner, 0).id, primary.id)
        XCTAssertEqual(try live(owner, 1).id, peer.id)
        _ = try api.perform(refresh, owner: owner)
        let job = try poll(owner, with: primary)
        var invalid = result(job, account: second)
        invalid["open"] = ["invalid"]
        XCTAssertThrowsError(try api.perform(invalid, owner: owner))
        _ = try api.perform(result(job, account: second, open: [peer.id]), owner: owner)
        var changed = try XCTUnwrap(owner.snapshot)
        XCTAssertFalse(changed.spaces[0].tabs.contains { $0.id == primary.id })
        XCTAssertEqual(changed.spaces[1].tabs.first { $0.id == peer.id }?.pinned, false)
        XCTAssertNotEqual(try live(owner, 1).id, peer.id)
        XCTAssertEqual(changed.spaces[1].folders.first?.live?.sessionIdentity, second)
        XCTAssertFalse(changed.clearLiveAccount(saved, profile: changed.profiles[0].id, open: []))

        _ = try api.perform(refresh, owner: owner)
        let current = try live(owner, 0)
        let signedOut = result(try poll(owner, with: current), account: "", signedOut: true)
        XCTAssertTrue(try api.perform(signedOut, owner: owner).flag("changed"))
        let cleared = try XCTUnwrap(owner.snapshot)
        XCTAssertEqual(cleared.spaces[0].tabs.first { $0.id == current.id }?.pinned, false)
        XCTAssertFalse(cleared.spaces.flatMap(\.tabs).contains { $0.liveItem != nil })
        XCTAssertNil(cleared.profiles[0].preferences?.liveFolderSources.first?.sessionIdentity)
        XCTAssertTrue(cleared.spaces[2].folders.isEmpty)
    }

    func testMixedAccountsAcrossWebsiteQueriesClearSavedItemsAndDiscardPartialResults() throws {
        let owner = try fixture()
        let api = owner.integrations
        let source = try website(owner, authored: true)
        for _ in 0..<2 { _ = try api.perform(result(poll(owner), account: first), owner: owner) }
        _ = try live(owner, 0)
        _ = try api.perform(request("refresh", owner, source: source), owner: owner)
        _ = try api.perform(result(poll(owner), account: first), owner: owner)
        let reply = try api.perform(result(poll(owner), account: second), owner: owner)
        XCTAssertTrue(reply.flag("changed"))
        XCTAssertFalse(owner.snapshot?.spaces[0].tabs.contains { $0.liveItem != nil } == true)
        XCTAssertNil(owner.snapshot?.spaces[0].folders.first?.live?.sessionIdentity)
    }

    func testDiscoveryReusesTheVerifiedConnectionAndRefreshesANewSpaceImmediately() throws {
        let owner = try fixture()
        let api = owner.integrations
        let source = try website(owner)
        _ = try api.perform(result(poll(owner), account: first), owner: owner)
        let page = try XCTUnwrap(owner.snapshot?.spaces[1].tabs.first)
        let probe = try poll(owner, with: page)
        XCTAssertEqual(probe.id("existing"), page.id)
        XCTAssertTrue(try api.perform(result(probe, account: first), owner: owner).flag("changed"))
        XCTAssertEqual(owner.snapshot?.spaces[1].folders.first?.live?.connectionID, source.connectionID)
        let job = try poll(owner)
        XCTAssertNotNil(job.id("ticket"))
        _ = try api.perform(result(job, account: first), owner: owner)
        XCTAssertEqual(try live(owner, 0).liveItem, try live(owner, 1).liveItem)
        XCTAssertNil(try poll(owner, with: page)["ticket"])
    }

    func testDiscoveryRechecksConsentProfileAndAccountBeforeAttaching() throws {
        for reason in ["disabled", "profile", "account", "paused", "unmounted"] {
            let owner = try fixture()
            let api = owner.integrations
            let source = try website(owner)
            _ = try api.perform(result(poll(owner), account: first), owner: owner)
            let page = try XCTUnwrap(owner.snapshot?.spaces[1].tabs.first)
            let probe = try poll(owner, with: page)
            XCTAssertEqual(probe.id("existing"), page.id)
            switch reason {
            case "disabled":
                var edit = try request("liveSettings", owner)
                edit["minutes"] = 5
                edit["automatic"] = true
                edit["discover"] = false
                _ = try api.perform(edit, owner: owner)
            case "profile":
                try owner.mutate { $0.spaces[1].tabs[0].profileID = $0.profiles[1].id }
            case "paused":
                _ = try api.perform(request("pause", owner, source: source), owner: owner)
            default: break
            }
            let reply = result(
                probe, account: reason == "account" ? second : first, open: reason == "unmounted" ? [] : nil)
            _ = try api.perform(reply, owner: owner)
            XCTAssertTrue(owner.snapshot?.spaces[1].folders.isEmpty == true, reason)
        }
    }

    func testEffectivePeriodAndFilterValidationOnCreationAndEdit() throws {
        let owner = try fixture()
        let api = owner.integrations
        var input = try request("liveSave", owner)
        input["service"] = "GitHub"
        input["session"] = true
        input["url"] = "https://github.com"
        input["issues"] = true
        input["reviews"] = true
        XCTAssertThrowsError(try api.perform(input, owner: owner))
        input["assigned"] = true
        _ = try api.perform(input, owner: owner)
        let settings = try api.perform(["op": "settings", "section": "live"], owner: owner)
        let connection = try XCTUnwrap((settings["connections"] as? [IntegrationData])?.first)
        XCTAssertEqual(settings.string("defaultPeriod"), "month")
        XCTAssertEqual(connection.string("period"), "month")
        input["id"] = connection["id"]
        input["revision"] = connection["revision"]
        input["assigned"] = false
        XCTAssertThrowsError(try api.perform(input, owner: owner))
        input["pulls"] = true
        input["period"] = "allTime"
        _ = try api.perform(input, owner: owner)
        XCTAssertEqual(owner.snapshot?.spaces[0].folders.first?.live?.effectiveActivityPeriod, .allTime)
    }

    func testDiscoverySkipsTokenConnectionsAndRechecksNewRegistrations() throws {
        let owner = try fixture()
        let page = try XCTUnwrap(owner.snapshot?.spaces[1].tabs.first)
        let probe = try poll(owner, with: page)
        XCTAssertEqual(probe.id("existing"), page.id)
        let token = LiveFolderSource(service: .gitlab)
        let profile = try XCTUnwrap(owner.snapshot?.profiles[0].id)
        XCTAssertTrue(try owner.mutate { $0.configureLiveConnection(token, profile: profile) })
        _ = try owner.integrations.perform(result(probe, account: first), owner: owner)
        XCTAssertNil(try poll(owner, with: page)["ticket"])
        XCTAssertTrue(owner.snapshot?.spaces[1].folders.isEmpty == true)
        XCTAssertEqual(
            owner.snapshot?.profiles[0].preferences?.liveFolderSources.first?.connectionID, token.connectionID)
    }

    func testEmptyLegacyFiltersRemainEditableAndTokenSourcesRequireUsableQueries() throws {
        let owner = try fixture()
        var source = try website(owner)
        source.includeAssigned = false
        let profile = try XCTUnwrap(source.profileID)
        XCTAssertTrue(try owner.mutate { $0.configureLiveConnection(source, profile: profile) })
        var repair = try request("liveSave", owner, source: source)
        repair["session"] = true
        repair["url"] = "https://gitlab.com"
        repair["issues"] = true
        repair["assigned"] = true
        _ = try owner.integrations.perform(repair, owner: owner)
        XCTAssertTrue(try poll(owner).string("url").contains("/dashboard/issues"))
        for service in [LiveFolderService.github, .gitlab, .linear, .jira] {
            var token = LiveFolderSource(service: service)
            if service == .jira { token.site = URL(string: "https://work.example") }
            token.includeAssigned = false
            token.includeAuthored = false
            token.includeMentions = false
            token.includePullRequests = false
            XCTAssertTrue(token.isValid)
            XCTAssertFalse(token.canRefresh)
            token.includeAssigned = true
            XCTAssertTrue(token.canRefresh)
        }
    }

    func testPartialRefreshOnlyClearsAnAccountAlreadyKnownToHaveChanged() throws {
        let owner = try fixture()
        let api = owner.integrations
        let source = try website(owner, authored: true)
        for _ in 0..<2 { _ = try api.perform(result(poll(owner), account: first), owner: owner) }
        let saved = try live(owner, 0)
        for account in [first, second] {
            _ = try api.perform(request("refresh", owner, source: source), owner: owner)
            _ = try api.perform(result(poll(owner), account: account), owner: owner)
            let failed: IntegrationData = ["op": "result", "ticket": try poll(owner).string("ticket")]
            _ = try api.perform(failed, owner: owner)
            if account == first { XCTAssertEqual(try live(owner, 0).id, saved.id) }
        }
        XCTAssertFalse(owner.snapshot?.spaces[0].tabs.contains { $0.liveItem != nil } == true)
        XCTAssertNil(owner.snapshot?.spaces[0].folders.first?.live?.sessionIdentity)
    }

    func testSameServiceConnectionsKeepStableNamesAndTheAttachedRevision() throws {
        let owner = try fixture()
        let api = owner.integrations
        let profile = try XCTUnwrap(owner.snapshot?.profiles.first?.id)
        _ = try owner.mutate {
            $0.addSpace(name: "Empty", profileID: profile, isPrivate: false) != nil
        }
        for index in 0...1 {
            var create = try request("liveSave", owner, space: index)
            create["service"] = "Feeds"
            create["feeds"] = "https://news.example/feed/\(index)"
            _ = try api.perform(create, owner: owner)
        }
        func rows(_ index: Int) throws -> [IntegrationData] {
            var read = try request("settings", owner, space: index)
            read["section"] = "live"
            return try XCTUnwrap(api.perform(read, owner: owner)["connections"] as? [IntegrationData])
        }
        let second = try XCTUnwrap(owner.snapshot?.spaces[1].folders.first?.live)
        let choices = try rows(3)
        XCTAssertEqual(choices.map { $0.string("label") }, ["Feeds 1", "Feeds 2"])
        _ = try api.perform(request("addExisting", owner, space: 3, source: second), owner: owner)
        for index in [1, 3] {
            let data = try rows(index)
            XCTAssertEqual(data.count, 1)
            let item = try XCTUnwrap(data.first)
            XCTAssertTrue(item.flag("attached"))
            XCTAssertEqual(item.string("label"), "Feeds 2")
            XCTAssertEqual(item.id("id"), second.connectionID)
            XCTAssertEqual(item.id("revision"), second.revision)
        }
        XCTAssertEqual(try rows(0).first?.string("label"), "Feeds 1")
    }

    func testManualReadSurvivesDeletionOfTheOriginalSpace() async throws {
        let owner = try fixture()
        let feed = FixtureFeed()
        let api = DesktopIntegrations(fetch: { try await feed.fetch($0) })
        var settings = try request("liveSettings", owner)
        settings["automatic"] = false
        settings["minutes"] = 5
        _ = try api.perform(settings, owner: owner)
        var input = try request("liveSave", owner)
        input["service"] = "Feeds"
        input["feeds"] = "https://news.example/feed"
        _ = try api.perform(input, owner: owner)
        let source = try XCTUnwrap(owner.snapshot?.spaces[0].folders.first?.live)
        _ = try api.perform(["op": "poll"], owner: owner)
        _ = try api.perform(request("addExisting", owner, space: 1, source: source), owner: owner)
        _ = try owner.mutate {
            $0.deleteSpace(at: 0)
            return true
        }
        for _ in 0..<200 {
            if try api.perform(["op": "poll"], owner: owner).flag("changed") { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(try live(owner, 0).liveItem?.title, "Article 1")
        let calls = await feed.calls
        XCTAssertEqual(calls, 1)
    }

    func testControlledFeedAttachesDuringRefreshAndRetainsOpenPeerOnExpiry() async throws {
        let owner = try fixture()
        let feed = FixtureFeed()
        let api = DesktopIntegrations(fetch: { try await feed.fetch($0) })
        var input = try request("liveSave", owner)
        input["service"] = "Feeds"
        input["feeds"] = "https://news.example/feed"
        _ = try api.perform(input, owner: owner)
        let source = try XCTUnwrap(owner.snapshot?.spaces[0].folders.first?.live)
        _ = try api.perform(["op": "poll"], owner: owner)
        _ = try api.perform(request("addExisting", owner, space: 1, source: source), owner: owner)
        func finish(open: [UUID]) async throws {
            for _ in 0..<200 {
                let poll: IntegrationData = ["op": "poll", "open": open.map(\.uuidString)]
                if try api.perform(poll, owner: owner).flag("changed") { return }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTFail("Feed did not update")
        }
        try await finish(open: [])
        let primary = try live(owner, 0)
        let peer = try live(owner, 1)
        XCTAssertNotEqual(primary.id, peer.id)
        XCTAssertEqual(primary.liveItem?.title, "Article 1")
        XCTAssertEqual(primary.liveItem, peer.liveItem)
        _ = try api.perform(request("refresh", owner, space: 1, source: source), owner: owner)
        try await finish(open: [peer.id])
        let calls = await feed.calls
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(owner.snapshot?.spaces[0].tabs.contains { $0.id == primary.id } == true)
        XCTAssertEqual(owner.snapshot?.spaces[1].tabs.first { $0.id == peer.id }?.pinned, false)
        XCTAssertEqual(try live(owner, 1).liveItem?.title, "Article 2")
        XCTAssertTrue(owner.snapshot?.spaces[2].folders.isEmpty == true)
    }
}
