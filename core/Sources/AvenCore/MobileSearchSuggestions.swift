import Foundation

extension SearchSuggestions {
    package static func address(_ query: String, preferences: ProfilePreferences) -> URL? {
        guard preferences.suggestions, query.count <= 200,
            !query.contains("://"), !query.contains("@"),
            query.range(
                of: #"(?i)(?:^|[?&;\s])(password|passwd|authorization|bearer|api[_-]?key|token|secret)\s*[:=\s]"#,
                options: .regularExpression) == nil
        else { return nil }
        let endpoint: String
        let term: String
        switch preferences.searchEngine {
        case .duckDuckGo:
            endpoint = "https://duckduckgo.com/ac/?type=list"
            term = "q"
        case .google:
            endpoint = "https://www.google.com/complete/search?client=firefox"
            term = "q"
        case .bing:
            endpoint = "https://www.bing.com/osjson.aspx"
            term = "query"
        case .brave:
            endpoint = "https://search.brave.com/api/suggest?rich=false"
            term = "q"
        case .ecosia:
            endpoint = "https://ac.ecosia.org/autocomplete?type=list"
            term = "q"
        }
        guard var address = URLComponents(string: endpoint) else { return nil }
        address.queryItems = (address.queryItems ?? []) + [URLQueryItem(name: term, value: query)]
        return address.url
    }
}
