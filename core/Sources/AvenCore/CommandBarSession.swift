import Foundation

package struct CommandBarSession {
    package struct Lookup: Equatable {
        let windowSession: UUID
        package let query: String
        package let profileID: UUID
        let providerID: UUID?
        let addingSplit: Bool

        package func sharesResultsContext(with other: Self) -> Bool {
            windowSession == other.windowSession && profileID == other.profileID
                && providerID == other.providerID && addingSplit == other.addingSplit
        }

        package func canRequestSuggestions(isPrivate: Bool) -> Bool {
            !isPrivate && providerID == nil && (2...200).contains(query.count)
        }
    }

    package struct HistoryRequest: Equatable {
        package let lookup: Lookup
        let generation: UUID
    }

    package struct SuggestionRequest: Equatable {
        package let lookup: Lookup
        package let url: URL

        package init(lookup: Lookup, url: URL) {
            self.lookup = lookup
            self.url = url
        }
    }

    package enum Submission {
        case none
        case navigate(String, split: Bool)
        case search(String, provider: SearchProvider?, split: Bool)
        case selectTab(UUID, split: Bool)
    }

    private let windowSession = UUID()
    package var query = ""
    package var selectedIndex = 0
    private var preview: CommandPreview?
    package var hasPreview: Bool { preview != nil }
    package private(set) var provider: SearchProvider?
    private var history: (lookup: Lookup, rows: [HistoryMatch])?
    package private(set) var historyUnavailable = false
    private var historyRequest: HistoryRequest?
    private var suggestions: (request: SuggestionRequest, rows: [String])?

    package init() {}

    package static func navigationTab(editingCurrent: Bool, selectedTab: AvenTab?) -> UUID? {
        guard editingCurrent, let selectedTab, !selectedTab.isEssential else { return nil }
        return selectedTab.id
    }

    package func historyUnavailable(for lookup: Lookup) -> Bool {
        historyUnavailable && history?.lookup == lookup
    }

    package var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    package func lookup(profileID: UUID, addingSplit: Bool) -> Lookup {
        Lookup(
            windowSession: windowSession, query: query, profileID: profileID, providerID: provider?.id,
            addingSplit: addingSplit)
    }

    package mutating func resetSelection() {
        selectedIndex = 0
        preview = nil
    }

    package mutating func queryChanged() {
        resetSelection()
        suggestions = nil
        history = nil
        historyUnavailable = false
    }

    package mutating func clearProvider() {
        provider = nil
        resetSelection()
    }

    @discardableResult
    package mutating func retireMissingProvider(in providers: [SearchProvider]) -> Bool {
        guard let provider, !providers.contains(provider) else { return false }
        clearProvider()
        return true
    }

    // History can arrive after a user has selected a suggestion or closed tab.
    // Keep Return on the same result when earlier rows are inserted.
    package mutating func retainSelection(from previous: [CommandCatalogRow], in rows: [CommandCatalogRow]) {
        guard previous.indices.contains(selectedIndex) else { return }
        switch previous[selectedIndex] {
        case .destination(.suggestion), .destination(.closed):
            selectedIndex = rows.firstIndex(of: previous[selectedIndex]) ?? 0
        default: break
        }
    }

    package mutating func clampSelection(rowCount: Int) { selectedIndex = min(selectedIndex, max(0, rowCount - 1)) }

    package mutating func moveSelection(by offset: Int, rowCount: Int) {
        selectedIndex = min(max(0, selectedIndex + offset), max(0, rowCount - 1))
    }

    package func selected(from rows: [CommandBarResult]) -> CommandBarResult? {
        rows.indices.contains(selectedIndex) ? rows[selectedIndex] : nil
    }

    // Only explicit selection previews a result. The draft still owns all lookups and Return.
    package mutating func previewSelection(in rows: [CommandCatalogRow]) {
        preview = rows.indices.contains(selectedIndex) ? rows[selectedIndex].preview : nil
    }

    package func previewText(in rows: [CommandCatalogRow]) -> String? {
        guard let preview, rows.contains(where: { $0.preview == preview }) else { return nil }
        return preview.text
    }

    // Late history can insert rows before the selection. Never substitute the new occupant.
    @discardableResult
    package mutating func reconcileSelection(in rows: [CommandCatalogRow]) -> Bool {
        guard let preview else {
            clampSelection(rowCount: rows.count)
            return true
        }
        guard let index = rows.firstIndex(where: { $0.preview == preview }) else {
            resetSelection()
            return false
        }
        selectedIndex = index
        return true
    }

    package enum Completion: Equatable {
        case provider(SearchProvider)
        case fill(String)
    }

    package func completion(in rows: [CommandCatalogRow], tab: Bool, input: NavigationInput?) -> Completion? {
        guard rows.indices.contains(selectedIndex) else { return nil }
        let row = rows[selectedIndex]
        if tab, let provider = CommandCatalogRow.providerForTab(row, rows: rows, input: input) {
            return .provider(provider)
        }
        guard let text = row.preview?.text, text != query || preview != nil else { return nil }
        return .fill(text)
    }

    package mutating func beginHistory(for lookup: Lookup) -> HistoryRequest? {
        history = nil
        historyUnavailable = false
        historyRequest = nil
        guard lookup.providerID == nil else { return nil }
        let request = HistoryRequest(lookup: lookup, generation: UUID())
        historyRequest = request
        return request
    }

    package mutating func finishHistory(_ rows: [HistoryMatch]?, request: HistoryRequest, current: Lookup) {
        guard request == historyRequest, request.lookup == current else { return }
        historyRequest = nil
        history = (request.lookup, rows ?? [])
        historyUnavailable = rows == nil
    }

    package func mostVisited(for lookup: Lookup, excluding urls: [URL]) -> [HistoryMatch] {
        guard lookup.query.isEmpty, lookup.providerID == nil, let history, history.lookup == lookup else { return [] }
        let frequent = history.rows.sorted {
            if $0.visitCount != $1.visitCount { return $0.visitCount > $1.visitCount }
            return $0.visitedAt > $1.visitedAt
        }
        return CommandBarResult.matches(
            tabs: [], history: frequent, closedTabs: [], suggestions: [], excluding: urls
        ).compactMap {
            if case .history(let entry) = $0 { return entry }
            return nil
        }
    }

    package mutating func clearSuggestions() { suggestions = nil }

    package mutating func finishSuggestions(_ rows: [String], request: SuggestionRequest, current: SuggestionRequest?) {
        if request == current { suggestions = (request, rows) }
    }

    // Clients can supply a platform-resolved destination, including an explicit rejection.
    // Resolution changes which destinations are valid. Ranking is always shared.
    package enum Ordering {
        case automatic
        case adaptive(NavigationInput?)
    }

    /// Only a single name or name prefix should take Return away from a web search.
    /// A URL path, an old search parameter or a word inside a longer title is weaker evidence.
    private func preferredTab(in tabs: [AvenTab], input: NavigationInput?) -> Int? {
        guard case .search = input, !tabs.isEmpty else { return nil }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, text.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }

        func matchesHost(_ url: URL) -> Bool {
            guard let host = url.host?.lowercased() else { return false }
            return host.hasPrefix(text) || host.split(separator: ".").dropLast().contains { $0.hasPrefix(text) }
        }
        func matchesTitle(_ title: String, url: URL) -> Bool {
            guard title.lowercased().hasPrefix(text) else { return false }
            // An existing results page often starts its title with the previous query.
            let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return !parameters.contains { item in
                ["q", "query", "search"].contains(item.name.lowercased())
                    && item.value?.lowercased().hasPrefix(text) == true
            }
        }
        return tabs.firstIndex { tab in
            if matchesHost(tab.url) || matchesTitle(tab.displayTitle, url: tab.url) { return true }
            guard tab.pinned, let original = tab.pinnedURL else { return false }
            return matchesHost(original) || matchesTitle(tab.pinnedTitle ?? "", url: original)
        }
    }

    package func results(
        tabs: @autoclosure () -> [AvenTab], providers: @autoclosure () -> [SearchProvider],
        closed: @autoclosure () -> some Sequence<AvenTab>, excluding urls: @autoclosure () -> [URL],
        suggestions request: SuggestionRequest?, history lookup: Lookup? = nil, ordering: Ordering = .automatic
    ) -> [CommandBarResult] {
        if provider != nil { return hasQuery ? [.navigation] : [] }
        let open = tabs()
        let providers = providers().map(CommandBarResult.provider)
        let input: NavigationInput?
        switch ordering {
        case .automatic: input = NavigationInput.resolve(query, applicationForURL: { _ in nil })
        case .adaptive(let resolved): input = resolved
        }
        var excluded = urls()
        if case .page(let url) = input { excluded.append(url) }
        var matches = CommandBarResult.matches(
            tabs: open, history: history.flatMap { $0.lookup == lookup ? $0.rows : nil } ?? [],
            closedTabs: closed(),
            suggestions: suggestions.flatMap { $0.request == request ? $0.rows : nil } ?? [], excluding: excluded)
        guard hasQuery else { return matches }
        if let index = preferredTab(in: open, input: input) {
            let preferred = matches.remove(at: index)
            matches.insert(preferred, at: 0)
            matches.insert(contentsOf: providers + [.navigation], at: open.count)
        } else {
            matches.insert(contentsOf: providers, at: open.count)
            matches.insert(.navigation, at: 0)
        }
        return matches
    }

    package mutating func submit(_ item: CommandBarResult, canNavigate: Bool, addingSplit: Bool) -> Submission {
        switch item {
        case .provider(let selected):
            provider = selected
            query = ""
            suggestions = nil
            resetSelection()
            return .none
        case .navigation:
            guard canNavigate else { return .none }
            if let provider { return .search(query, provider: provider, split: addingSplit) }
            return .navigate(query, split: addingSplit)
        case .tab(let tab): return .selectTab(tab.id, split: addingSplit)
        case .history(let match): return .navigate(match.url.absoluteString, split: addingSplit)
        case .closed(let tab): return .navigate(tab.url.absoluteString, split: addingSplit)
        case .suggestion(let text): return .search(text, provider: nil, split: addingSplit)
        }
    }
}

// Match destinations independently of live metadata such as title, favicon and visit count.
private enum CommandPreview: Equatable {
    case tab(UUID, URL)
    case closed(UUID, URL)
    case history(URL)
    case suggestion(String)

    var text: String {
        switch self {
        case .tab(_, let url), .closed(_, let url), .history(let url):
            NavigationInput.withoutCredentials(url).absoluteString
        case .suggestion(let text): text
        }
    }
}

extension CommandCatalogRow {
    fileprivate var preview: CommandPreview? {
        guard case .destination(let result) = self else { return nil }
        switch result {
        case .tab(let tab): return tab.folioID == nil ? .tab(tab.id, tab.url) : nil
        case .closed(let tab): return tab.folioID == nil ? .closed(tab.id, tab.url) : nil
        case .history(let entry): return .history(entry.url)
        case .suggestion(let text):
            guard text.rangeOfCharacter(from: .newlines) == nil else { return nil }
            return .suggestion(text)
        case .navigation, .provider: return nil
        }
    }
}
