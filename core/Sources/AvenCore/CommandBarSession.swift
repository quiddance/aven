import Foundation

package struct CommandBarSession {
    package struct Lookup: Equatable {
        let windowSession: UUID
        package let query: String
        package let profileID: UUID
        let providerID: UUID?
        let addingSplit: Bool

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

    package mutating func queryChanged() {
        selectedIndex = 0
        suggestions = nil
        history = nil
        historyUnavailable = false
    }

    package mutating func clearProvider() {
        provider = nil
        selectedIndex = 0
    }

    package mutating func clampSelection(rowCount: Int) { selectedIndex = min(selectedIndex, max(0, rowCount - 1)) }

    package mutating func moveSelection(by offset: Int, rowCount: Int) {
        selectedIndex = min(max(0, selectedIndex + offset), max(0, rowCount - 1))
    }

    package func selected(from rows: [CommandBarResult]) -> CommandBarResult? {
        rows.indices.contains(selectedIndex) ? rows[selectedIndex] : nil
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

    package mutating func clearSuggestions() { suggestions = nil }

    package mutating func finishSuggestions(_ rows: [String], request: SuggestionRequest, current: SuggestionRequest?) {
        if request == current { suggestions = (request, rows) }
    }

    package func results(
        tabs: @autoclosure () -> [AvenTab], providers: @autoclosure () -> [SearchProvider],
        closed: @autoclosure () -> [AvenTab], excluding urls: @autoclosure () -> [URL],
        suggestions request: SuggestionRequest?, history lookup: Lookup? = nil
    ) -> [CommandBarResult] {
        if provider != nil { return hasQuery ? [.navigation] : [] }
        return providers().map(CommandBarResult.provider) + (hasQuery ? [.navigation] : [])
            + CommandBarResult.matches(
                tabs: tabs(), history: history.flatMap { $0.lookup == lookup ? $0.rows : nil } ?? [],
                closedTabs: closed(),
                suggestions: suggestions.flatMap { $0.request == request ? $0.rows : nil } ?? [], excluding: urls())
    }

    package mutating func submit(_ item: CommandBarResult, canNavigate: Bool, addingSplit: Bool) -> Submission {
        switch item {
        case .provider(let selected):
            provider = selected
            query = ""
            suggestions = nil
            selectedIndex = 0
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
