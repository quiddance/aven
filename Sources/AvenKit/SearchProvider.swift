import Foundation

public struct SearchProvider: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let queryURL: String

    public init?(id: UUID = UUID(), name: String, queryURL: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = queryURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%s", with: "{query}")
        let authority = template.components(separatedBy: "://").dropFirst().joined(separator: "://")
            .prefix { !"/?#".contains($0) }
        guard !name.isEmpty, template.contains("{query}"),
            let parts = URLComponents(string: template.replacingOccurrences(of: "{query}", with: "aven-query")),
            ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
            let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
            !authority.isEmpty, !authority.contains("{query}"), parts.url != nil
        else { return nil }
        self.id = id
        self.name = name
        self.queryURL = template
    }

    public func url(for query: String) -> URL? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard !text.isEmpty, let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: queryURL.replacingOccurrences(of: "{query}", with: encoded))
    }

    public var faviconURL: URL? {
        guard var parts = URLComponents(string: queryURL.replacingOccurrences(of: "{query}", with: "")) else {
            return nil
        }
        parts.path = "/favicon.ico"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard
            let provider = SearchProvider(
                id: try values.decode(UUID.self, forKey: .id),
                name: try values.decode(String.self, forKey: .name),
                queryURL: try values.decode(String.self, forKey: .queryURL)
            )
        else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid search provider"))
        }
        self = provider
    }
}

extension AvenStore {
    public func commandBarTabs(matching query: String) -> [AvenTab] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentTabID = selectedTab?.id
        let matches = space.tabs.enumerated().filter {
            if $0.element.id == currentTabID { return false }
            if commandBarAddsSplit && visibleTabIDs.contains($0.element.id) { return false }
            return query.isEmpty || $0.element.displayTitle.localizedCaseInsensitiveContains(query)
                || $0.element.title.localizedCaseInsensitiveContains(query)
                || $0.element.url.absoluteString.localizedCaseInsensitiveContains(query)
        }.sorted {
            let first = $0.element.lastVisitedAt ?? .distantPast
            let second = $1.element.lastVisitedAt ?? .distantPast
            return first == second ? $0.offset < $1.offset : first > second
        }.map(\.element)
        return query.isEmpty ? Array(matches.prefix(5)) : matches
    }

    public func commandBarProviders(matching query: String) -> [SearchProvider] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return profilePreferences(commandProfileID).searchProviders.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
    }
}
