import AvenKit
import SwiftUI

enum CommandBarResult: Equatable {
    case provider(SearchProvider), navigation, tab(AvenTab), history(HistoryMatch), closed(AvenTab), suggestion(String)

    static func matches(
        tabs: [AvenTab], history: [HistoryMatch], closedTabs: [AvenTab], suggestions: [String], excluding urls: [URL]
    ) -> [Self] {
        var shown = Set((tabs.map(\.url) + urls).map(destination))
        func unique<T>(_ rows: [T], by url: KeyPath<T, URL>) -> [T] {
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
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_") && !["fbclid", "gclid"].contains(name)
            }
            if destinationItems.count != query.count {
                parts.percentEncodedQueryItems = destinationItems.isEmpty ? nil : destinationItems
            }
        }
        return parts.url ?? url
    }
}

struct CommandBar: View {
    @ObservedObject var store: AvenStore
    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var suggestions: (request: SuggestionRequest, rows: [String])?
    @State private var suggestionSession: (profileID: UUID, session: URLSession)?
    @State private var provider: SearchProvider?
    @State private var history = [HistoryMatch]()
    @State private var historyUnavailable = false

    private let secondaryText = Color.primary.opacity(0.72)
    private static let rowHeight: CGFloat = 43
    private static let rowSpacing: CGFloat = 3
    private static let resultsPadding: CGFloat = 8
    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var lookup: Lookup {
        Lookup(query: query, profileID: store.commandProfileID, providerID: provider?.id)
    }

    private var suggestionRequest: SuggestionRequest? {
        let lookup = lookup
        guard !store.isPrivate, lookup.providerID == nil, (2...200).contains(lookup.query.count),
            case .search = NavigationInput.resolve(lookup.query),
            let url = store.engine?.suggestionURL(for: lookup.query, profile: lookup.profileID.uuidString)
        else { return nil }
        return SuggestionRequest(lookup: lookup, url: url)
    }

    private var suggestionWarmup: SuggestionWarmup? {
        let profileID = store.commandProfileID
        guard store.commandBarPresented, !store.isPrivate,
            let url = store.engine?.suggestionURL(for: "", profile: profileID.uuidString),
            let request = Self.suggestionWarmupRequest(for: url)
        else { return nil }
        return SuggestionWarmup(profileID: profileID, request: request)
    }

    static func suggestionWarmupRequest(for endpoint: URL) -> URLRequest? {
        guard var origin = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
            origin.scheme?.lowercased() == "https", origin.host?.isEmpty == false
        else { return nil }
        origin.user = nil
        origin.password = nil
        origin.path = "/"
        origin.query = nil
        origin.fragment = nil
        guard let url = origin.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        return request
    }

    private func results(for request: SuggestionRequest?) -> [CommandBarResult] {
        if provider != nil { return hasQuery ? [.navigation] : [] }
        let providers = store.commandBarProviders(matching: query).map(CommandBarResult.provider)
        var excludedURLs: [URL] = []
        if store.commandBarAddsSplit {
            excludedURLs = store.visibleTabIDs.compactMap { store.tab($0)?.url }
        }
        if case .page(let url) = NavigationInput.resolve(query) { excludedURLs.append(url) }
        return providers + (hasQuery ? [.navigation] : [])
            + CommandBarResult.matches(
                tabs: store.commandBarTabs(matching: query), history: history,
                closedTabs: store.commandBarClosedTabs(matching: query),
                suggestions: suggestions.flatMap { $0.request == request ? $0.rows : nil } ?? [],
                excluding: excludedURLs)
    }

    static func width(for windowWidth: CGFloat) -> CGFloat {
        min(max(0, windowWidth - 32), max(600, min(740, windowWidth * 0.64)))
    }

    static func resultsHeight(for windowHeight: CGFloat, rowCount: Int) -> CGFloat {
        let rows = CGFloat(max(1, rowCount))
        let contentHeight = rows * rowHeight + (rows - 1) * rowSpacing + 2 * resultsPadding
        return min(contentHeight, 384, max(0, windowHeight * 0.54))
    }

    private var action: (title: String, symbol: String, available: Bool) {
        if let provider { return ("Search \(provider.name)", "magnifyingglass", hasQuery) }
        switch NavigationInput.resolve(query) {
        case .search: return ("Search the Web", "magnifyingglass", true)
        case .page: return ("Open URL", "arrow.up.right", true)
        case .application(_, let handler):
            return ("Open in \(handler.deletingPathExtension().lastPathComponent)", "arrow.up.right", true)
        case nil: return ("Cannot Open Address", "exclamationmark.circle", false)
        }
    }

    var body: some View {
        let request = suggestionRequest
        let warmup = suggestionWarmup
        let items = results(for: request)
        let rowCount = max(1, items.count) + (historyUnavailable ? 1 : 0)
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if let provider {
                        SearchProviderBadge(provider: provider, store: store) {
                            self.provider = nil
                            selectedIndex = 0
                        }
                    } else {
                        Image(systemName: "magnifyingglass").foregroundStyle(secondaryText).padding(.leading, 6)
                    }
                    CommandBarInput(
                        text: $query,
                        placeholder: provider.map { "Search \($0.name)…" }
                            ?? (store.commandBarAddsSplit ? "Add a Tab to Split View…" : "Search or Enter URL…"),
                        command: handleCommand
                    )
                }.padding(10).frame(minHeight: 66)
                Divider().opacity(0.5)
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: Self.rowSpacing) {
                            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                                row(item, index: index).id(index)
                            }
                            if items.isEmpty {
                                Text(
                                    provider.map { "Enter a search for \($0.name)." }
                                        ?? "Enter a web address or search."
                                )
                                .font(.system(size: 12)).foregroundStyle(secondaryText)
                                .padding(.horizontal, 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Self.rowHeight)
                            }
                            if historyUnavailable {
                                Text("Browsing history is temporarily unavailable.")
                                    .font(.system(size: 11)).foregroundStyle(secondaryText)
                                    .padding(.horizontal, 8).frame(height: Self.rowHeight)
                            }
                        }.padding(Self.resultsPadding)
                    }
                    .frame(height: Self.resultsHeight(for: geometry.size.height, rowCount: rowCount))
                    .onChange(of: selectedIndex) { _, index in scroll.scrollTo(index) }
                }
            }
            .frame(width: Self.width(for: geometry.size.width))
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 28, y: 12)
            .padding(.top, max(32, geometry.size.height * 0.24))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            if store.commandBarEditsCurrentTab { query = store.selectedTab?.url.absoluteString ?? "" }
        }
        .onDisappear {
            suggestionSession?.session.invalidateAndCancel()
            suggestionSession = nil
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
            suggestions = nil
            history = []
            historyUnavailable = false
        }
        .onChange(of: items.count) { _, count in selectedIndex = min(selectedIndex, max(0, count - 1)) }
        .task(id: warmup) {
            guard let warmup, !Task.isCancelled, warmup == suggestionWarmup else { return }
            let session = session(for: warmup.profileID)
            _ = try? await session.data(for: warmup.request, delegate: WarmupDelegate())
        }
        .task(id: request) {
            await suggest(request)
        }
        .task(id: lookup) {
            await loadHistory()
        }
        .accessibilityAddTraits(.isModal)
    }

    @MainActor private func loadHistory() async {
        history = []
        historyUnavailable = false
        guard provider == nil else { return }
        let requestedQuery = query
        let requestedProfile = store.commandProfileID
        do {
            let rows = try await store.commandBarHistory(matching: query)
            guard !Task.isCancelled, query == requestedQuery, store.commandProfileID == requestedProfile,
                provider == nil
            else { return }
            history = rows
        } catch {
            if !Task.isCancelled { historyUnavailable = true }
        }
    }

    private struct Lookup: Equatable {
        let query: String
        let profileID: UUID
        let providerID: UUID?
    }

    private struct SuggestionRequest: Equatable {
        let lookup: Lookup
        let url: URL
    }

    private struct SuggestionWarmup: Equatable {
        let profileID: UUID
        let request: URLRequest
    }

    private final class WarmupDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    @MainActor private func suggest(_ request: SuggestionRequest?) async {
        guard !Task.isCancelled else { return }
        suggestions = nil
        guard let request else { return }
        do {
            try await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, store.commandBarPresented, request == suggestionRequest else { return }
            let session = session(for: request.lookup.profileID)
            let (bytes, response) = try await session.bytes(from: request.url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                response.expectedContentLength <= 1_048_576
            else { return }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 1_048_576, !Task.isCancelled else { return }
                data.append(byte)
            }
            guard !Task.isCancelled, store.commandBarPresented, request == suggestionRequest else { return }
            suggestions = (request, SearchSuggestions.parse(data))
        } catch {}
    }

    @MainActor private func session(for profileID: UUID) -> URLSession {
        if let suggestionSession, suggestionSession.profileID == profileID { return suggestionSession.session }
        suggestionSession?.session.invalidateAndCancel()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: configuration)
        suggestionSession = (profileID, session)
        return session
    }

    private func dismiss() { store.commandBarPresented = false }

    private func handleCommand(_ selector: Selector) -> Bool {
        switch NSStringFromSelector(selector) {
        case "insertNewline:":
            let items = results(for: suggestionRequest)
            if items.indices.contains(selectedIndex) { submit(items[selectedIndex]) }
        case "moveDown:": selectedIndex = min(max(0, results(for: suggestionRequest).count - 1), selectedIndex + 1)
        case "moveUp:": selectedIndex = max(0, selectedIndex - 1)
        case "insertTab:":
            let items = results(for: suggestionRequest)
            guard items.indices.contains(selectedIndex), case .provider = items[selectedIndex] else { return false }
            submit(items[selectedIndex])
        case "deleteBackward:":
            guard query.isEmpty, provider != nil else { return false }
            provider = nil
            selectedIndex = 0
        default: return false
        }
        return true
    }

    private func submit(_ item: CommandBarResult) {
        switch item {
        case .provider(let selected):
            provider = selected
            query = ""
            suggestions = nil
            selectedIndex = 0
        case .navigation:
            guard action.available else { return }
            if let provider {
                store.search(query, provider: provider, addingSplit: store.commandBarAddsSplit)
            } else {
                store.navigate(query, addingSplit: store.commandBarAddsSplit)
            }
        case .tab(let tab):
            if store.commandBarAddsSplit { store.addTabToSplit(tab.id) } else { store.selectTab(tab.id) }
            dismiss()
        case .history(let match): store.navigate(match.url.absoluteString, addingSplit: store.commandBarAddsSplit)
        case .closed(let tab): store.navigate(tab.url.absoluteString, addingSplit: store.commandBarAddsSplit)
        case .suggestion(let text): store.search(text, addingSplit: store.commandBarAddsSplit)
        }
    }

    @ViewBuilder private func row(_ item: CommandBarResult, index: Int) -> some View {
        switch item {
        case .provider(let provider):
            result(item, title: provider.name, subtitle: "Press Tab to search", symbol: "magnifyingglass", index: index)
            {
                submit(item)
            }
        case .navigation:
            result(item, title: query, subtitle: action.title, symbol: action.symbol, index: index) { submit(item) }
                .disabled(!action.available)
        case .tab(let tab):
            result(
                item, title: tab.displayTitle, subtitle: store.commandBarAddsSplit ? "Add to Split" : "Switch to Tab",
                symbol: "globe", index: index
            ) {
                submit(item)
            }
        case .history(let match):
            result(
                item, title: match.displayTitle, detail: Self.displayAddress(match.url), subtitle: "History",
                symbol: "clock", index: index
            ) { submit(item) }
        case .closed(let tab):
            result(
                item, title: tab.displayTitle, detail: Self.displayAddress(tab.url), subtitle: "Closed Tab",
                symbol: "clock", index: index
            ) { submit(item) }
        case .suggestion(let text):
            result(item, title: text, subtitle: "Search", symbol: "magnifyingglass", index: index) { submit(item) }
        }
    }

    static func displayAddress(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.host ?? "" }
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.url?.absoluteString ?? ""
    }

    @ViewBuilder private func icon(_ item: CommandBarResult, fallback: String) -> some View {
        switch item {
        case .tab(let tab), .closed(let tab): TabFavicon(tab: tab, store: store)
        case .history(let match): WebsiteFavicon(url: match.url, store: store)
        case .provider(let provider):
            if let url = provider.faviconURL {
                WebsiteFavicon(url: url, store: store, fallback: fallback)
            } else {
                Image(systemName: fallback)
            }
        case .navigation:
            if case .page(let url) = NavigationInput.resolve(query) {
                WebsiteFavicon(url: url, store: store)
            } else {
                Image(systemName: fallback)
            }
        case .suggestion: Image(systemName: fallback)
        }
    }

    private func result(
        _ item: CommandBarResult, title: String, detail: String? = nil, subtitle: String, symbol: String,
        index: Int, action: @escaping () -> Void
    )
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 12) {
                icon(item, fallback: symbol).frame(width: 20, height: 20).foregroundStyle(secondaryText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(1)
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(secondaryText).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(secondaryText)
                if index == selectedIndex {
                    Image(systemName: "return").font(.system(size: 10)).foregroundStyle(secondaryText)
                }
            }.font(.system(size: 13)).padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: Self.rowHeight)
                .contentShape(Rectangle())
                .background(
                    Color.primary.opacity(index == selectedIndex ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(AvenButtonStyle(layout: .row))
            .environment(\.sidebarHoverEnabled, index != selectedIndex)
            .onHover { if $0 { selectedIndex = index } }
            .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
    }
}
