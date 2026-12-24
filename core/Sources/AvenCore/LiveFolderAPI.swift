import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct LiveFolderCredential: Codable, Sendable {
    public let secret: String
    public let user: String
    public init(secret: String, user: String = "") { self.secret = secret; self.user = user }
}

public enum LiveFolderAPIError: LocalizedError {
    case credentials, permissions, rateLimited, unavailable, invalid, tooMany
    public var errorDescription: String? {
        switch self {
        case .credentials: "Reconnect this integration with a valid access token. Your pins are still available."
        case .permissions: "This connection cannot read the requested items. Check its read permissions."
        case .rateLimited: "The service has limited requests. Aven will retry later; your pins are still available."
        case .unavailable: "Couldn’t refresh this folder. Your existing pins are still available."
        case .invalid: "The service returned an unsupported response. Your existing pins are still available."
        case .tooMany: "This source returned too many items. Narrow its filters before refreshing again."
        }
    }
}

public enum LiveFolderAPI {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public static func load(_ source: LiveFolderSource, credential: LiveFolderCredential?, fetch: Fetch) async throws
        -> [LiveFolderItem]
    {
        guard source.sessionURL == nil, source.canRefresh else { throw LiveFolderAPIError.invalid }
        if source.service != .feeds {
            guard let secret = credential?.secret, !secret.isEmpty, secret.utf8.count <= 8192,
                !secret.contains("\r"), !secret.contains("\n")
            else { throw LiveFolderAPIError.credentials }
        }
        let items: [LiveFolderItem]
        switch source.service {
        case .github: items = try await github(source, credential: credential, fetch: fetch)
        case .gitlab: items = try await gitlab(source, credential: credential, fetch: fetch)
        case .linear: items = try await linear(source, credential: credential, fetch: fetch)
        case .jira: items = try await jira(source, credential: credential, fetch: fetch)
        case .feeds:
            var entries = [LiveFolderItem]()
            for url in source.feeds {
                let (data, response) = try await get(url, source: source, credential: nil, fetch: fetch)
                entries += try LiveFeedParser.parse(data, source: response.url ?? url)
                guard entries.count <= 5000 else { throw LiveFolderAPIError.tooMany }
            }
            items = entries
        }
        guard items.count <= 5000, items.allSatisfy(\.isValid) else { throw LiveFolderAPIError.tooMany }
        guard try JSONEncoder().encode(items).count <= 8 * 1024 * 1024 else { throw LiveFolderAPIError.tooMany }
        return items
    }

    private static func get(
        _ url: URL, source: LiveFolderSource, credential: LiveFolderCredential?, body: [String: Any]? = nil,
        fetch: Fetch
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Aven", forHTTPHeaderField: "User-Agent")
        request.setValue(
            source.service == .feeds
                ? "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.5"
                : "application/json", forHTTPHeaderField: "Accept")
        if let credential {
            switch source.service {
            case .github:
                request.setValue("Bearer " + credential.secret, forHTTPHeaderField: "Authorization")
                request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            case .gitlab: request.setValue(credential.secret, forHTTPHeaderField: "PRIVATE-TOKEN")
            case .linear: request.setValue(credential.secret, forHTTPHeaderField: "Authorization")
            case .jira:
                if !credential.user.isEmpty {
                    let encoded = Data((credential.user + ":" + credential.secret).utf8).base64EncodedString()
                    request.setValue("Basic " + encoded, forHTTPHeaderField: "Authorization")
                } else {
                    request.setValue("Bearer " + credential.secret, forHTTPHeaderField: "Authorization")
                }
            case .feeds: break
            }
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await fetch(request)
        try Task.checkCancellation()
        guard data.count <= LiveFeedParser.maximumBytes else { throw LiveFolderAPIError.tooMany }
        switch response.statusCode {
        case 200: return (data, response)
        case 401: throw LiveFolderAPIError.credentials
        case 403:
            if response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                throw LiveFolderAPIError.rateLimited
            }
            throw LiveFolderAPIError.permissions
        case 429: throw LiveFolderAPIError.rateLimited
        default: throw LiveFolderAPIError.unavailable
        }
    }

    private static func url(_ base: URL, path: String, query: [String: String] = [:]) throws -> URL {
        guard var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw LiveFolderAPIError.invalid
        }
        parts.queryItems =
            query.isEmpty ? nil : query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw LiveFolderAPIError.invalid }
        return url
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LiveFolderAPIError.invalid
        }
        return object
    }

    private static func item(
        _ row: [String: Any], key: String = "id", address: String = "web_url", title: String = "title", reason: String
    ) throws -> LiveFolderItem {
        let identifier = row[key] as? String ?? (row[key] as? NSNumber)?.stringValue
        guard let identifier, let link = row[address] as? String, let url = URL(string: link),
            let text = row[title] as? String
        else { throw LiveFolderAPIError.invalid }
        let item = LiveFolderItem(key: identifier, url: url, title: text, reasons: [reason])
        guard item.isValid else { throw LiveFolderAPIError.invalid }
        return item
    }

    private static func github(_ source: LiveFolderSource, credential: LiveFolderCredential?, fetch: Fetch) async throws
        -> [LiveFolderItem]
    {
        guard let base = URL(string: "https://api.github.com") else { throw LiveFolderAPIError.invalid }
        let user = try object(
            await get(try url(base, path: "user"), source: source, credential: credential, fetch: fetch).0)
        guard let login = user["login"] as? String,
            login.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil
        else { throw LiveFolderAPIError.invalid }
        var filters = [(String, String)]()
        if source.includeAssigned { filters.append(("assignee:" + login, "Assigned")) }
        if source.includeAuthored { filters.append(("author:" + login, "Created by you")) }
        if source.includeMentions { filters.append(("mentions:" + login, "Mentioned")) }
        if source.includeReviews && source.includePullRequests {
            filters.append(("is:pr review-requested:" + login, "Review requested"))
        }
        var items = [LiveFolderItem]()
        for (filter, reason) in filters {
            let kind =
                source.includeIssues && source.includePullRequests ? "" : source.includeIssues ? "is:issue " : "is:pr "
            for page in 1...10 {
                let endpoint = try url(
                    base, path: "search/issues",
                    query: [
                        "q": "is:open " + kind + filter + source.githubActivityQualifier(),
                        "per_page": "100", "page": String(page), "sort": "updated",
                    ])
                let result = try object(await get(endpoint, source: source, credential: credential, fetch: fetch).0)
                guard let total = result["total_count"] as? Int, let rows = result["items"] as? [[String: Any]] else {
                    throw LiveFolderAPIError.invalid
                }
                guard total <= 1000, result["incomplete_results"] as? Bool != true else {
                    throw LiveFolderAPIError.tooMany
                }
                items += try rows.map { row in
                    var item = try item(row, address: "html_url", reason: reason)
                    item.reasons.append(row["pull_request"] == nil ? "Issue" : "Pull request")
                    return item
                }
                if rows.count < 100 || page * 100 >= total { break }
            }
        }
        return items
    }

    private static func gitlab(_ source: LiveFolderSource, credential: LiveFolderCredential?, fetch: Fetch) async throws
        -> [LiveFolderItem]
    {
        guard let base = source.site ?? URL(string: "https://gitlab.com") else { throw LiveFolderAPIError.invalid }
        var items = [LiveFolderItem]()
        var scopes = [(String, String)]()
        if source.includeAssigned { scopes.append(("assigned_to_me", "Assigned")) }
        if source.includeAuthored { scopes.append(("created_by_me", "Created by you")) }
        for (path, enabled) in [("merge_requests", source.includePullRequests), ("issues", source.includeIssues)]
        where enabled {
            var queries = scopes
            if path == "merge_requests", source.includeReviews {
                queries.append(("reviews_for_me", "Review requested"))
            }
            for (scope, reason) in queries {
                items += try await gitlabPages(
                    base, path: path, query: ["state": "opened", "scope": scope], reason: reason, source: source,
                    credential: credential, fetch: fetch)
            }
        }
        if source.includeMentions {
            for (type, enabled) in [("MergeRequest", source.includePullRequests), ("Issue", source.includeIssues)]
            where enabled {
                items += try await gitlabPages(
                    base, path: "todos", query: ["state": "pending", "action": "mentioned", "type": type],
                    reason: "Mentioned", source: source, credential: credential, fetch: fetch)
            }
        }
        guard items.count <= 5000 else { throw LiveFolderAPIError.tooMany }
        return items
    }

    private static func gitlabPages(
        _ base: URL, path: String, query: [String: String], reason: String, source: LiveFolderSource,
        credential: LiveFolderCredential?, fetch: Fetch
    ) async throws -> [LiveFolderItem] {
        var items = [LiveFolderItem]()
        for page in 1...50 {
            let query = query.merging(["per_page": "100", "page": String(page)]) { _, next in next }
            let (data, response) = try await get(
                try url(base, path: "api/v4/" + path, query: query), source: source, credential: credential,
                fetch: fetch)
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw LiveFolderAPIError.invalid
            }
            for row in rows {
                let target = path == "todos" ? row["target"] as? [String: Any] : row
                guard let target else { throw LiveFolderAPIError.invalid }
                if path == "todos", target["state"] as? String != "opened" { continue }
                let received = try item(target, address: "web_url", reason: reason)
                let prefix = received.url.path.contains("/merge_requests/") ? "mr:" : "issue:"
                items.append(
                    LiveFolderItem(
                        key: prefix + received.key, url: received.url, title: received.title, reasons: received.reasons)
                )
            }
            if response.value(forHTTPHeaderField: "X-Next-Page") == "" || rows.count < 100 { return items }
        }
        throw LiveFolderAPIError.tooMany
    }

    private static func linear(_ source: LiveFolderSource, credential: LiveFolderCredential?, fetch: Fetch) async throws
        -> [LiveFolderItem]
    {
        guard let base = URL(string: "https://api.linear.app/graphql") else { throw LiveFolderAPIError.invalid }
        let viewer = try object(
            await get(base, source: source, credential: credential, body: ["query": "{ viewer { id } }"], fetch: fetch)
                .0)
        guard viewer["errors"] == nil, let data = viewer["data"] as? [String: Any],
            let user = data["viewer"] as? [String: Any], let id = user["id"] as? String
        else { throw LiveFolderAPIError.invalid }
        var filter = [[String: Any]]()
        if source.includeAssigned { filter.append(["assignee": ["id": ["eq": id]]]) }
        if source.includeAuthored { filter.append(["creator": ["id": ["eq": id]]]) }
        guard !filter.isEmpty else { return [] }
        let query =
            "query AvenLiveIssues($filter: IssueFilter, $after: String) { issues(first: 100, after: $after, filter: $filter) { nodes { id identifier title url assignee { id } creator { id } } pageInfo { hasNextPage endCursor } } }"
        var cursor: String?
        var items = [LiveFolderItem]()
        for _ in 0..<50 {
            var variables: [String: Any] = [
                "filter": ["or": filter, "state": ["type": ["nin": ["completed", "canceled"]]]]
            ]
            if let cursor { variables["after"] = cursor }
            let result = try object(
                await get(
                    base, source: source, credential: credential, body: ["query": query, "variables": variables],
                    fetch: fetch
                ).0)
            guard result["errors"] == nil, let data = result["data"] as? [String: Any],
                let issues = data["issues"] as? [String: Any],
                let rows = issues["nodes"] as? [[String: Any]], let page = issues["pageInfo"] as? [String: Any],
                let more = page["hasNextPage"] as? Bool
            else { throw LiveFolderAPIError.invalid }
            items += try rows.map { row in
                var reasons = [String]()
                if source.includeAssigned, (row["assignee"] as? [String: Any])?["id"] as? String == id {
                    reasons.append("Assigned")
                }
                if source.includeAuthored, (row["creator"] as? [String: Any])?["id"] as? String == id {
                    reasons.append("Created by you")
                }
                guard let first = reasons.first else { throw LiveFolderAPIError.invalid }
                var item = try item(row, address: "url", reason: first)
                item.reasons = reasons
                return item
            }
            if !more { return items }
            guard let next = page["endCursor"] as? String, next != cursor else { throw LiveFolderAPIError.invalid }
            cursor = next
        }
        throw LiveFolderAPIError.tooMany
    }

    private static func jira(_ source: LiveFolderSource, credential: LiveFolderCredential?, fetch: Fetch) async throws
        -> [LiveFolderItem]
    {
        guard let base = source.site else { throw LiveFolderAPIError.invalid }
        let cloud = base.host?.lowercased().hasSuffix(".atlassian.net") == true
        if cloud && credential?.user.isEmpty != false { throw LiveFolderAPIError.credentials }
        var conditions = [(String, String)]()
        if source.includeAssigned { conditions.append(("assignee = currentUser()", "Assigned")) }
        if source.includeAuthored { conditions.append(("reporter = currentUser()", "Reported by you")) }
        var items = [LiveFolderItem]()
        for (condition, reason) in conditions {
            items += try await jiraPages(
                source, credential: credential, base: base, cloud: cloud,
                jql: condition + " AND resolution = Unresolved ORDER BY updated DESC", reason: reason, fetch: fetch)
            guard items.count <= 5000 else { throw LiveFolderAPIError.tooMany }
        }
        return items
    }

    private static func jiraPages(
        _ source: LiveFolderSource, credential: LiveFolderCredential?, base: URL,
        cloud: Bool, jql: String, reason: String, fetch: Fetch
    ) async throws -> [LiveFolderItem] {
        var items = [LiveFolderItem]()
        var cursor: String?
        var offset = 0
        for _ in 0..<50 {
            var body: [String: Any] = ["jql": jql, "maxResults": 100, "fields": ["summary", "status"]]
            if cloud { if let cursor { body["nextPageToken"] = cursor } } else { body["startAt"] = offset }
            let endpoint = try url(base, path: cloud ? "rest/api/3/search/jql" : "rest/api/2/search")
            let result = try object(
                await get(endpoint, source: source, credential: credential, body: body, fetch: fetch).0)
            guard let rows = result["issues"] as? [[String: Any]] else { throw LiveFolderAPIError.invalid }
            for row in rows {
                guard let key = row["key"] as? String, let fields = row["fields"] as? [String: Any],
                    let title = fields["summary"] as? String
                else { throw LiveFolderAPIError.invalid }
                let item = LiveFolderItem(
                    key: key, url: try url(base, path: "browse/" + key), title: key + " · " + title, reasons: [reason])
                guard item.isValid else { throw LiveFolderAPIError.invalid }
                items.append(item)
            }
            if cloud {
                if result["isLast"] as? Bool == true { return items }
                guard let next = result["nextPageToken"] as? String else { throw LiveFolderAPIError.invalid }
                guard next != cursor else { throw LiveFolderAPIError.invalid }
                cursor = next
            } else {
                offset += rows.count
                guard let total = result["total"] as? Int else { throw LiveFolderAPIError.invalid }
                if offset >= total { return items }
                if rows.isEmpty { throw LiveFolderAPIError.invalid }
            }
        }
        throw LiveFolderAPIError.tooMany
    }
}
