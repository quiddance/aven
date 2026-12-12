import Foundation
import XCTest
@testable import AvenCore

final class LiveFolderWebsiteTests: XCTestCase {
    func testWebsiteQueriesUsePersonalViewsAndRespectOriginWorkspaceAndSelectedFilters() throws {
        let addresses = [
            "https://github.com/example/repo", "https://gitlab.com/example/repo",
            "https://linear.app/acme/issue/ACME-1/test", "https://acme.atlassian.net/browse/ACME-1",
        ]
        for address in addresses {
            let source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: address)!))
            let queries = LiveFolderWebsiteQuery.queries(for: source)
            XCTAssertFalse(queries.isEmpty)
            for query in queries {
                XCTAssertTrue(query.acceptsPage(query.url))
                XCTAssertFalse(query.acceptsPage(URL(string: "https://other.example/search")!))
                XCTAssertFalse(
                    query.acceptsPage(
                        URL(
                            string: query.url.absoluteString.replacingOccurrences(
                                of: query.url.host!, with: query.url.host! + ".evil.test"))!))
                var changed = URLComponents(url: query.url, resolvingAgainstBaseURL: false)!
                changed.queryItems = []
                if query.url.query != nil { XCTAssertFalse(query.acceptsPage(changed.url!)) }
            }
        }
        var github = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: addresses[0])!))
        github.includeAuthored = false; github.includeMentions = false; github.includeReviews = false
        github.includeIssues = false
        let query = try XCTUnwrap(LiveFolderWebsiteQuery.queries(for: github).first)
        XCTAssertEqual(
            URLComponents(url: query.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value,
            "is:open assignee:@me" + github.githubActivityQualifier())
        XCTAssertEqual(
            URLComponents(url: query.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "type" }?
                .value,
            "pullrequests")
        XCTAssertNil(LiveFolderWebsiteQuery.source(for: URL(string: "https://linear.app/docs/my-issues")!))
        XCTAssertNil(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com.evil.test/")!))
        var legacy = LiveFolderSource(service: .github)
        let data = try JSONEncoder().encode(legacy)
        legacy = try JSONDecoder().decode(LiveFolderSource.self, from: data)
        XCTAssertNil(legacy.sessionURL, "Existing token connections must not silently change authentication")
    }

    func testGitHubUnionsIndependentPersonalFeedsInTheirMatchingSearchCategories() throws {
        let source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        let queries = LiveFolderWebsiteQuery.queries(for: source)
        XCTAssertEqual(queries.count, 7)
        XCTAssertEqual(queries.filter { $0.reason == "Review requested" }.count, 1)
        for query in queries {
            let parts = try XCTUnwrap(URLComponents(url: query.url, resolvingAgainstBaseURL: false))
            let filter = try XCTUnwrap(parts.queryItems?.first { $0.name == "q" }?.value)
            let category = try XCTUnwrap(parts.queryItems?.first { $0.name == "type" }?.value)
            XCTAssertFalse(filter.contains(" OR "))
            XCTAssertFalse(filter.contains("("))
            XCTAssertTrue(filter.hasPrefix("is:open "))
            if query.reason == "Review requested" {
                XCTAssertEqual(category, "pullrequests")
                XCTAssertEqual(filter, "is:open review-requested:@me" + source.githubActivityQualifier())
            }
            let snapshot = EssentialPageSnapshot(
                url: query.url, title: "", signedOut: false, signedIn: true,
                items: [
                    .init(url: URL(string: "https://github.com/a/b/pull/1")!, title: "PR"),
                    .init(url: URL(string: "https://github.com/a/b/issues/2")!, title: "Issue"),
                ], mediaTitle: nil, mediaArtist: nil)
            XCTAssertEqual(query.items(in: snapshot).map(\.title), category == "pullrequests" ? ["PR"] : ["Issue"])
        }
    }

    func testGitHubPaginationFollowsOnlyTheSameFiltersAndHasABound() throws {
        let source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        let query = try XCTUnwrap(LiveFolderWebsiteQuery.queries(for: source).first)
        func snapshot(_ query: LiveFolderWebsiteQuery, links: [URL]) -> EssentialPageSnapshot {
            EssentialPageSnapshot(
                url: query.url, title: "", signedOut: false, signedIn: true,
                items: links.map { .init(url: $0, title: "Next") }, mediaTitle: nil, mediaArtist: nil)
        }
        var current = query
        for page in 2...10 {
            var parts = try XCTUnwrap(URLComponents(url: query.url, resolvingAgainstBaseURL: false))
            parts.queryItems?.append(.init(name: "p", value: String(page)))
            current = try XCTUnwrap(current.nextPage(in: snapshot(current, links: [try XCTUnwrap(parts.url)])))
        }
        var end = try XCTUnwrap(URLComponents(url: query.url, resolvingAgainstBaseURL: false))
        end.queryItems?.append(.init(name: "p", value: "11"))
        XCTAssertNil(current.nextPage(in: snapshot(current, links: [try XCTUnwrap(end.url)])))
        XCTAssertNil(
            query.nextPage(
                in: snapshot(
                    query,
                    links: [
                        URL(string: "https://github.com/search?type=pullrequests&q=is:open+author:@me&p=2")!,
                        URL(
                            string:
                                "https://github.com.evil.test/search?type=pullrequests&q=is:open+review-requested:@me&p=2"
                        )!,
                    ])))
    }

    func testWebsiteResultsRequireSignedInIdentityAndRejectUnrelatedOrForeignWorkspaceLinks() throws {
        let source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        let query = try XCTUnwrap(LiveFolderWebsiteQuery.queries(for: source).first)
        let snapshot = EssentialPageSnapshot(
            url: query.url, title: "", signedOut: false, signedIn: true,
            items: [
                .init(url: URL(string: "https://github.com/a/b/pull/1/files#diff")!, title: "Change"),
                .init(url: URL(string: "https://github.com/a/b/actions/runs/1")!, title: "Unrelated run"),
                .init(url: URL(string: "https://github.com.evil.test/a/b/pull/2")!, title: "Foreign"),
            ], mediaTitle: nil, mediaArtist: nil)
        XCTAssertEqual(query.items(in: snapshot).map(\.url.absoluteString), ["https://github.com/a/b/pull/1"])
        let signedOut = EssentialPageSnapshot(
            url: query.url, title: "", signedOut: true, signedIn: nil, items: snapshot.items, mediaTitle: nil,
            mediaArtist: nil)
        XCTAssertTrue(query.items(in: signedOut).isEmpty)
        let linear = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://linear.app/acme")!))
        let linearQuery = try XCTUnwrap(LiveFolderWebsiteQuery.queries(for: linear).first)
        let wrongWorkspace = EssentialPageSnapshot(
            url: linearQuery.url, title: "", signedOut: false, signedIn: true,
            items: [.init(url: URL(string: "https://linear.app/other/issue/OTHER-1/test")!, title: "Wrong workspace")],
            mediaTitle: nil, mediaArtist: nil)
        XCTAssertTrue(linearQuery.items(in: wrongWorkspace).isEmpty)
    }

    func testPartialWebsiteRefreshRetainsUnseenItemsAndPrunesOnlyConfirmedClosedWork() throws {
        var workspace = Workspace()
        let profile = workspace.spaces[0].profileID, space = workspace.spaces[0].id
        let source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: "https://github.com")!))
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        let owned = try XCTUnwrap(workspace.spaces[0].folders[0].live)
        let first = LiveFolderItem(key: "one", url: URL(string: "https://github.com/a/b/pull/1")!, title: "One")
        let unseen = LiveFolderItem(key: "two", url: URL(string: "https://github.com/a/b/pull/2")!, title: "Two")
        _ = workspace.refreshProfileLiveFolders(
            profile: profile, connection: owned.connectionID, revision: owned.revision, items: [first, unseen],
            openTabs: [])
        _ = workspace.refreshProfileLiveFolders(
            profile: profile, connection: owned.connectionID, revision: owned.revision, items: [first], openTabs: [],
            retainingMissing: true)
        XCTAssertEqual(workspace.spaces[0].tabs.filter { $0.folderID == folder }.count, 2)
        workspace.spaces[0].selectedTabID = nil
        _ = workspace.refreshProfileLiveFolders(
            profile: profile, connection: owned.connectionID, revision: owned.revision, items: [first], openTabs: [],
            retainingMissing: true, removing: ["two"])
        XCTAssertEqual(workspace.spaces[0].tabs.compactMap(\.liveItem).map(\.key), ["one"])
    }
}
