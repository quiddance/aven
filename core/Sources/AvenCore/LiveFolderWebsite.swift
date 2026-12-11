import Foundation

public struct LiveFolderWebsiteQuery: Sendable {
    public let source: LiveFolderSource
    public let url: URL
    public let reason: String

    public static func accountURL(_ address: URL, service: LiveFolderService) -> URL? {
        guard EssentialService.safe(address), var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.query = nil; parts.fragment = nil
        if service == .github, parts.host?.lowercased() == "www.github.com" { parts.host = "github.com" }
        if service == .gitlab, parts.host?.lowercased() == "www.gitlab.com" { parts.host = "gitlab.com" }
        parts.path = service == .linear ? "/" + (address.pathComponents.dropFirst().first ?? "") : ""
        return parts.url
    }

    public static func source(for address: URL) -> LiveFolderSource? {
        guard let detected = EssentialService.detect(address) else { return nil }
        let service: LiveFolderService
        switch detected {
        case .github: service = .github
        case .gitlab: service = .gitlab
        case .linear: service = .linear
        case .jira: service = .jira
        default: return nil
        }
        guard let account = accountURL(address, service: service) else { return nil }
        var source = LiveFolderSource(service: service)
        source.sessionURL = account
        if service == .gitlab || service == .jira { source.site = account }
        return source.isValid && !queries(for: source).isEmpty ? source : nil
    }

    public static func queries(for source: LiveFolderSource) -> [Self] {
        guard source.isValid, let address = source.sessionURL,
            var base = URLComponents(url: address, resolvingAgainstBaseURL: false)
        else { return [] }
        base.query = nil; base.fragment = nil
        func query(_ path: String, _ parameters: [String: String], _ reason: String) -> Self? {
            var parts = base; parts.path = path
            parts.queryItems =
                parameters.isEmpty
                ? nil : parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let url = parts.url else { return nil }
            return Self(source: source, url: url, reason: reason)
        }
        switch source.service {
        case .github:
            var result: [Self] = []
            for (kind, enabled) in [("pullrequests", source.includePullRequests), ("issues", source.includeIssues)]
            where enabled {
                var filters: [(String, String)] = []
                if kind == "pullrequests", source.includeReviews {
                    filters.append(("review-requested:@me", "Review requested"))
                }
                if source.includeAssigned { filters.append(("assignee:@me", "Assigned")) }
                if source.includeAuthored { filters.append(("author:@me", "Created by you")) }
                if source.includeMentions { filters.append(("mentions:@me", "Mentioned")) }
                result += filters.compactMap {
                    query("/search", ["type": kind, "q": "is:open " + $0.0 + source.githubActivityQualifier()], $0.1)
                }
            }
            return result
        case .gitlab:
            var result: [Self] = []
            for kind in ["issues", "merge_requests"]
            where kind == "issues" ? source.includeIssues : source.includePullRequests {
                var scopes: [(String, String)] = []
                if source.includeAssigned { scopes.append(("assigned_to_me", "Assigned")) }
                if source.includeAuthored { scopes.append(("created_by_me", "Created")) }
                if kind == "merge_requests" && source.includeReviews {
                    scopes.append(("reviews_for_me", "Review requested"))
                }
                result += scopes.compactMap { query("/dashboard/" + kind, ["scope": $0.0, "state": "opened"], $0.1) }
            }
            if source.includeMentions {
                result += [query("/dashboard/todos", ["action_id": "4", "state": "pending"], "Mentioned")].compactMap {
                    $0
                }
            }
            return result
        case .linear:
            guard let workspace = address.pathComponents.dropFirst().first,
                !["login", "signup", "docs", "settings"].contains(workspace)
            else { return [] }
            var result: [Self] = []
            if source.includeAssigned {
                result += [query("/\(workspace)/my-issues/assigned", [:], "Assigned")].compactMap { $0 }
            }
            if source.includeAuthored {
                result += [query("/\(workspace)/my-issues/created", [:], "Created")].compactMap { $0 }
            }
            return result
        case .jira:
            var filters: [String] = []
            if source.includeAssigned { filters.append("assignee = currentUser()") }
            if source.includeAuthored { filters.append("reporter = currentUser()") }
            guard !filters.isEmpty else { return [] }
            return [
                query(
                    "/issues/",
                    [
                        "jql": "(" + filters.joined(separator: " OR ")
                            + ") AND resolution = Unresolved ORDER BY updated DESC"
                    ], "Your work")
            ].compactMap { $0 }
        case .feeds: return []
        }
    }

    public func acceptsPage(_ candidate: URL) -> Bool {
        guard EssentialService.safe(candidate), candidate.host?.lowercased() == url.host?.lowercased() else {
            return false
        }
        func path(_ url: URL) -> String {
            url.path.replacingOccurrences(of: "/dashboard/", with: "/-/").trimmingCharacters(
                in: CharacterSet(charactersIn: "/"))
        }
        guard path(candidate) == path(url) else { return false }
        let expected = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let actual = URLComponents(url: candidate, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return expected.allSatisfy(actual.contains)
    }

    package func nextPage(in snapshot: EssentialPageSnapshot) -> Self? {
        guard source.service == .github, acceptsPage(snapshot.url),
            var base = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let page = base.queryItems?.first { $0.name == "p" }?.value.flatMap(Int.init) ?? 1
        guard page < 10 else { return nil }
        base.queryItems?.removeAll { $0.name == "p" }
        guard let address = base.url else { return nil }
        let unpaged = Self(source: source, url: address, reason: reason)
        guard
            let next = snapshot.items.map(\.url).first(where: { candidate in
                guard unpaged.acceptsPage(candidate) else { return false }
                let pages =
                    URLComponents(url: candidate, resolvingAgainstBaseURL: false)?.queryItems?.filter {
                        $0.name == "p"
                    } ?? []
                return pages.count == 1 && pages[0].value.flatMap(Int.init) == page + 1
            })
        else { return nil }
        return Self(source: source, url: next, reason: reason)
    }

    public func items(in snapshot: EssentialPageSnapshot, closedOnly: Bool = false) -> [LiveFolderItem] {
        guard acceptsPage(snapshot.url), !snapshot.signedOut, snapshot.signedIn == true else { return [] }
        return snapshot.items.prefix(200).compactMap { item in
            guard EssentialService.safe(item.url), item.url.host?.lowercased() == url.host?.lowercased(),
                (closedOnly ? item.closed == true : item.closed != true), !item.title.isEmpty,
                var parts = URLComponents(url: item.url, resolvingAgainstBaseURL: false)
            else { return nil }
            let path = item.url.path
            let pattern: String
            switch source.service {
            case .github:
                let category = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
                    $0.name == "type"
                }?.value
                let kind = category == "pullrequests" ? "pull" : "issues"
                pattern = "^/[^/]+/[^/]+/(\(kind))/[0-9]+(?=/|$)"
            case .gitlab:
                let kind =
                    source.includeIssues && source.includePullRequests
                    ? "merge_requests|issues" : source.includeIssues ? "issues" : "merge_requests"
                pattern = "^/.+/-/(\(kind))/[0-9]+(?=/|$)"
            case .linear:
                guard item.url.pathComponents.dropFirst().first == source.sessionURL?.pathComponents.dropFirst().first
                else { return nil }
                pattern = "^/[^/]+/issue/[A-Za-z][A-Za-z0-9_-]*-[0-9]+(?=/|$)"
            case .jira: pattern = "^/browse/[A-Za-z][A-Za-z0-9_]*-[0-9]+(?=/|$)"
            case .feeds: return nil
            }
            guard let range = path.range(of: pattern, options: .regularExpression) else { return nil }
            parts.path = String(path[range]); parts.query = nil; parts.fragment = nil
            guard let canonical = parts.url else { return nil }
            return LiveFolderItem(
                key: canonical.absoluteString, url: canonical, title: String(item.title.prefix(500)), reasons: [reason])
        }
    }
}
