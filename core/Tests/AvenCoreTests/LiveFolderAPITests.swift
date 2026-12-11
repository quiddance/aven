import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import XCTest
@testable import AvenCore

final class LiveFolderAPITests: XCTestCase {
    func testGitHubUsesTheConnectedIdentityAndFollowsAllPages() async throws {
        var source = LiveFolderSource(service: .github)
        source.includeAuthored = false; source.includeMentions = false; source.includeReviews = false
        let rows = (1...100).map {
            ["id": $0, "html_url": "https://github.com/a/b/issues/\($0)", "title": "Issue \($0)"] as [String: Any]
        }
        let http = try ScriptedHTTP([
            ["login": "aven-test"], ["total_count": 101, "incomplete_results": false, "items": rows],
            [
                "total_count": 101, "incomplete_results": false,
                "items": [["id": 101, "html_url": "https://github.com/a/b/issues/101", "title": "Last"]],
            ],
        ])
        let items = try await LiveFolderAPI.load(
            source, credential: .init(secret: "fake-key"), fetch: { try await http.fetch($0) })
        XCTAssertEqual(items.count, 101)
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(requests[1].url?.absoluteString.contains("assignee:aven-test") == true)
        let query = try XCTUnwrap(URLComponents(url: XCTUnwrap(requests[1].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(
            query.queryItems?.first { $0.name == "q" }?.value,
            "is:open assignee:aven-test" + source.githubActivityQualifier())
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer fake-key")
        XCTAssertFalse(requests[0].url?.absoluteString.contains("fake-key") == true)
    }

    func testGitLabSeparatesIssueAndMergeRequestIDs() async throws {
        var source = LiveFolderSource(service: .gitlab, site: URL(string: "https://gitlab.example.test"))
        source.includeAuthored = false; source.includeMentions = false; source.includeReviews = false
        let http = try ScriptedHTTP([
            [["id": 7, "web_url": "https://gitlab.example.test/a/b/-/merge_requests/7", "title": "Review"]],
            [["id": 7, "web_url": "https://gitlab.example.test/a/b/-/issues/7", "title": "Issue"]],
        ])
        let items = try await LiveFolderAPI.load(
            source, credential: .init(secret: "fake"), fetch: { try await http.fetch($0) })
        XCTAssertEqual(Set(items.map(\.key)), ["mr:7", "issue:7"])
        let requests = await http.requests
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "PRIVATE-TOKEN") == "fake" })
    }

    func testLinearQueriesActiveIssuesWithBothOwnershipFilters() async throws {
        let http = try ScriptedHTTP([
            ["data": ["viewer": ["id": "person"]]],
            [
                "data": [
                    "issues": [
                        "nodes": [
                            [
                                "id": "issue", "url": "https://linear.app/team/issue/AV-1", "title": "A task",
                                "assignee": ["id": "person"], "creator": ["id": "person"],
                            ]
                        ], "pageInfo": ["hasNextPage": false],
                    ]
                ]
            ],
        ])
        let items = try await LiveFolderAPI.load(
            .init(service: .linear), credential: .init(secret: "fake"), fetch: { try await http.fetch($0) })
        XCTAssertEqual(items.map(\.title), ["A task"])
        XCTAssertEqual(items[0].reasons, ["Assigned", "Created by you"])
        let requests = await http.requests
        let body = String(decoding: try XCTUnwrap(requests[1].httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("assignee")); XCTAssertTrue(body.contains("creator"))
        XCTAssertTrue(body.contains("completed")); XCTAssertTrue(body.contains("canceled"))
    }

    func testJiraCloudUsesEnhancedSearchAndOpaquePagination() async throws {
        let row: [String: Any] = ["key": "AV-1", "fields": ["summary": "Task", "status": ["name": "Open"]]]
        let http = try ScriptedHTTP([
            ["issues": [row], "isLast": false, "nextPageToken": "next"], ["issues": [], "isLast": true],
        ])
        var source = LiveFolderSource(service: .jira, site: URL(string: "https://aven-test.atlassian.net"))
        source.includeAuthored = false
        let items = try await LiveFolderAPI.load(
            source, credential: .init(secret: "fake", user: "test@example.test"), fetch: { try await http.fetch($0) })
        XCTAssertEqual(items[0].url.absoluteString, "https://aven-test.atlassian.net/browse/AV-1")
        let requests = await http.requests
        XCTAssertEqual(requests[0].url?.path, "/rest/api/3/search/jql")
        XCTAssertTrue(String(decoding: try XCTUnwrap(requests[1].httpBody), as: UTF8.self).contains("nextPageToken"))
        XCTAssertTrue(requests[0].value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
    }

    func testJiraDataCenterUsesTheServerAPIAndBearerToken() async throws {
        let http = try ScriptedHTTP([["issues": [], "total": 0]])
        var source = LiveFolderSource(service: .jira, site: URL(string: "https://jira.example.test/jira"))
        source.includeAuthored = false
        _ = try await LiveFolderAPI.load(source, credential: .init(secret: "fake"), fetch: { try await http.fetch($0) })
        let requests = await http.requests
        XCTAssertEqual(requests[0].url?.path, "/jira/rest/api/2/search")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer fake")
    }

    func testJiraKeepsBothMatchingReasonsWhenAnIssueIsAssignedAndReportedByMe() async throws {
        let row: [String: Any] = ["key": "AV-1", "fields": ["summary": "Task"]]
        let http = try ScriptedHTTP([["issues": [row], "isLast": true], ["issues": [row], "isLast": true]])
        let source = LiveFolderSource(service: .jira, site: URL(string: "https://aven-test.atlassian.net"))
        let items = try await LiveFolderAPI.load(
            source, credential: .init(secret: "fake", user: "test@example.test"), fetch: { try await http.fetch($0) })
        var workspace = Workspace()
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: workspace.selectedSpaceID))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: workspace.selectedSpaceID, revision: source.revision, items: items, openTabs: [])
        XCTAssertEqual(workspace.spaces[0].tabs.count, 1)
        XCTAssertEqual(workspace.spaces[0].tabs[0].liveItem?.reasons, ["Assigned", "Reported by you"])
    }

    func testIncompleteGitHubAndPartialGraphQLResponsesFailInsteadOfReturningPartialLists() async throws {
        for service in [LiveFolderService.github, .linear] {
            let responses: [Any] =
                service == .github
                ? [["login": "test"], ["total_count": 1, "incomplete_results": true, "items": []]]
                : [
                    ["data": ["viewer": ["id": "person"]]],
                    ["data": ["issues": ["nodes": []]], "errors": [["message": "partial"]]],
                ]
            let http = try ScriptedHTTP(responses)
            do {
                _ = try await LiveFolderAPI.load(
                    .init(service: service), credential: .init(secret: "fake"), fetch: { try await http.fetch($0) })
                XCTFail("A partial list must not replace cached pins")
            } catch is LiveFolderAPIError {}
        }
    }

    func testFeedsHaveNoAccountHeadersAndRejectEntityDeclarationsAndUnsafeLinks() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/feed"))
        let atom = """
            <feed xmlns="http://www.w3.org/2005/Atom" xml:base="https://example.test/articles/">
              <entry><id>one</id><title>First &amp; second</title><link rel="self" href="/api/one"/><link rel="alternate" href="one"/></entry>
              <entry><id>unsafe</id><title>Unsafe</title><link href="javascript:alert(1)"/></entry>
            </feed>
            """
        let items = try LiveFeedParser.parse(Data(atom.utf8), source: url)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].url.absoluteString, "https://example.test/articles/one")
        XCTAssertEqual(items[0].title, "First & second")
        let malicious = "<!DOCTYPE rss [<!ENTITY x 'expanded'>]><rss><channel/></rss>"
        XCTAssertThrowsError(try LiveFeedParser.parse(Data(malicious.utf8), source: url))
        XCTAssertThrowsError(try LiveFeedParser.parse(try XCTUnwrap(malicious.data(using: .utf16)), source: url))
        let rss =
            "<rss><channel><item><title>Story</title><guid isPermaLink='false'>one</guid><link>/story</link></item></channel></rss>"
        let http = ScriptedHTTP(data: Data(rss.utf8))
        var source = LiveFolderSource(service: .feeds); source.feeds = [url]
        let loaded = try await LiveFolderAPI.load(source, credential: nil, fetch: { try await http.fetch($0) })
        XCTAssertEqual(loaded.count, 1)
        let requests = await http.requests
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Cookie"))
    }
}

private actor ScriptedHTTP {
    var requests = [URLRequest]()
    private var payloads: [Data]
    init(_ values: [Any]) throws { payloads = try values.map { try JSONSerialization.data(withJSONObject: $0) } }
    init(data: Data) { payloads = [data] }
    func fetch(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !payloads.isEmpty, let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            throw LiveFolderAPIError.invalid
        }
        return (payloads.removeFirst(), response)
    }
}
