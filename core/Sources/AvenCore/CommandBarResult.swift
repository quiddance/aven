import Foundation

public enum CommandBarResult: Equatable {
    case provider(SearchProvider), navigation, tab(AvenTab), history(HistoryMatch), closed(AvenTab), suggestion(String)

    /// Tab can scope a web search, but must never redirect a URL or an open tab.
    package func providerForTab(in rows: [Self], input: NavigationInput?) -> SearchProvider? {
        if case .provider(let provider) = self { return provider }
        guard case .navigation = self, case .search = input else { return nil }
        for case .provider(let provider) in rows { return provider }
        return nil
    }

    public static func matches(
        tabs: [AvenTab], history: [HistoryMatch], closedTabs: some Sequence<AvenTab>, suggestions: [String],
        excluding urls: [URL]
    ) -> [Self] {
        var shown = Set((tabs.map(\.url) + urls).map(destination))
        func unique<T>(_ rows: some Sequence<T>, by url: KeyPath<T, URL>) -> [T] {
            var matches: [T] = []
            for row in rows where shown.insert(destination(row[keyPath: url])).inserted {
                matches.append(row)
                if matches.count == 5 { break }
            }
            return matches
        }

        let past = unique(history, by: \.url).map(Self.history)
        let closed = unique(closedTabs, by: \.url).map(Self.closed)
        let searches = suggestions.filter { text in
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                url.host != nil
            else { return true }
            return shown.insert(destination(url)).inserted
        }
        return tabs.map(Self.tab) + past + closed + searches.map(Self.suggestion)
    }

    private static func destination(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { return url }
        parts.scheme = scheme
        parts.host = parts.host?.lowercased()
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        if parts.path.isEmpty { parts.path = "/" }
        if let query = parts.percentEncodedQueryItems {
            let destinationItems = query.filter { item in
                !PageLink.isTrackingParameter(item.name.lowercased())
            }
            if destinationItems.count != query.count {
                parts.percentEncodedQueryItems = destinationItems.isEmpty ? nil : destinationItems
            }
        }
        return parts.url ?? url
    }

    public static func displayAddress(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.host ?? "" }
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.url?.absoluteString ?? ""
    }

    public static func openTabs(
        matching query: String, in space: AvenSpace, excluding selectedTabID: UUID?,
        splitTabIDs: [UUID] = []
    ) -> [AvenTab] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var paths = [UUID: String]()
        if !query.isEmpty && !space.folders.isEmpty {
            let tree = FolderTree(pathsIn: space)
            paths = tree.folders.mapValues { tree.label($0.id) }
        }
        let matches = space.tabs.enumerated().filter {
            if $0.element.id == selectedTabID { return false }
            if splitTabIDs.contains($0.element.id) { return false }
            return query.isEmpty || $0.element.displayTitle.localizedCaseInsensitiveContains(query)
                || $0.element.folderID.flatMap { paths[$0] }?.localizedCaseInsensitiveContains(query) == true
                || $0.element.title.localizedCaseInsensitiveContains(query)
                || $0.element.url.absoluteString.localizedCaseInsensitiveContains(query)
                || ($0.element.pinned
                    && ($0.element.pinnedTitle?.localizedCaseInsensitiveContains(query) == true
                        || $0.element.pinnedURL?.absoluteString.localizedCaseInsensitiveContains(query) == true))
        }.sorted {
            let first = $0.element.lastVisitedAt ?? .distantPast
            let second = $1.element.lastVisitedAt ?? .distantPast
            return first == second ? $0.offset < $1.offset : first > second
        }.map(\.element)
        return query.isEmpty ? Array(matches.prefix(5)) : matches
    }

    public static func providers(matching query: String, from providers: [SearchProvider]) -> [SearchProvider] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return providers.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    public static func closedTabs(
        matching query: String, in archive: [ArchivedTab], profileID: UUID
    ) -> [AvenTab] {
        var seen = Set<URL>()
        return closedTabCandidates(matching: query, in: archive, profileID: profileID).filter {
            seen.insert($0.url).inserted
        }
    }

    /// Let the destination merger stop after five *distinct* results, after
    /// excluding open tabs, history, tiles and equivalent tracking URLs.
    package static func closedTabCandidates(
        matching query: String, in archive: [ArchivedTab], profileID: UUID
    ) -> some Sequence<AvenTab> {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Avoid rebuilding locale and range options for each archived field
        // on Darwin. Preserve localized, case-insensitive substring matching.
        func contains(_ value: String) -> Bool {
            #if canImport(Darwin)
                return (value as NSString).localizedCaseInsensitiveContains(text)
            #else
                return value.localizedCaseInsensitiveContains(text)
            #endif
        }
        return archive.reversed().lazy.filter { entry in
            guard entry.profileID == profileID else { return false }
            if text.isEmpty { return true }
            let tab = entry.tab
            if contains(tab.title) { return true }
            let display = tab.displayTitle
            return (display != tab.title && contains(display))
                || contains(tab.url.absoluteString)
        }.map(\.tab)
    }
}
