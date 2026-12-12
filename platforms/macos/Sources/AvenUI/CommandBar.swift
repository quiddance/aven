import AvenKit
import SwiftUI

struct CommandBar: View {
    @ObservedObject var store: AvenStore
    @State private var workflow = CommandBarSession()
    @State private var splitWarning: String?

    private var query: String { workflow.query }
    private var provider: SearchProvider? { workflow.provider }
    private var selectedIndex: Int { workflow.selectedIndex }
    private var historyUnavailable: Bool { workflow.historyUnavailable }
    private let secondaryText = Color.primary.opacity(0.72)
    private static let rowHeight: CGFloat = 43
    private static let rowSpacing: CGFloat = 3
    private static let resultsPadding: CGFloat = 8
    private var hasQuery: Bool { workflow.hasQuery }
    private var lookup: CommandBarSession.Lookup {
        workflow.lookup(profileID: store.commandProfileID, addingSplit: store.commandBarAddsSplit)
    }

    private var suggestionRequest: CommandBarSession.SuggestionRequest? {
        let lookup = lookup
        guard lookup.canRequestSuggestions(isPrivate: store.isPrivate),
            case .search = NavigationInput.resolve(lookup.query),
            let url = store.engine?.suggestionURL(for: lookup.query, profile: lookup.profileID.uuidString)
        else { return nil }
        return CommandBarSession.SuggestionRequest(lookup: lookup, url: url)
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

    private func results(for request: CommandBarSession.SuggestionRequest?) -> [CommandBarResult] {
        workflow.results(
            tabs: store.commandBarTabs(matching: query), providers: store.commandBarProviders(matching: query),
            closed: store.commandBarClosedTabs(matching: query), excluding: excludedURLs(), suggestions: request,
            history: store.isPrivate ? nil : lookup)
    }

    private func excludedURLs() -> [URL] {
        var urls = store.commandBarAddsSplit ? store.visibleTabIDs.compactMap { store.tab($0)?.url } : []
        if case .page(let url) = NavigationInput.resolve(query) { urls.append(url) }
        return urls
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
        let rowCount = max(1, items.count) + (historyUnavailable ? 1 : 0) + (splitWarning == nil ? 0 : 1)
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if let provider {
                        SearchProviderBadge(provider: provider, store: store) {
                            workflow.clearProvider()
                        }
                    } else {
                        Image(avenSymbol: "magnifyingglass").foregroundStyle(secondaryText).padding(.leading, 6)
                    }
                    CommandBarInput(
                        text: $workflow.query,
                        placeholder: provider.map { "Search \($0.name)…" }
                            ?? (store.commandBarAddsSplit ? "Add a Tab to Split View…" : "Search or Enter URL…"),
                        command: handleCommand
                    )
                    if store.selectedTab != nil && !store.commandBarAddsSplit {
                        Text("⌥↩ Add to Split")
                            .font(.system(size: 11)).foregroundStyle(secondaryText)
                            .fixedSize()
                            .accessibilityLabel("Option Return: Add to Split View")
                    }
                }.padding(10).frame(minHeight: 66)
                Divider().opacity(0.5)
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: Self.rowSpacing) {
                            if let splitWarning {
                                Label {
                                    Text(splitWarning)
                                } icon: {
                                    Image(avenSymbol: "exclamationmark.circle")
                                }
                                .font(.system(size: 12)).foregroundStyle(secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).frame(height: Self.rowHeight)
                                .id("split-warning")
                            }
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
                    .onChange(of: splitWarning) { _, warning in
                        if warning != nil { scroll.scrollTo("split-warning", anchor: .top) }
                    }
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
            if store.commandBarEditsCurrentTab { workflow.query = store.selectedTab?.url.absoluteString ?? "" }
        }
        .onChange(of: query) {
            workflow.queryChanged(); splitWarning = nil
        }
        .onChange(of: store.canAddSplit) { splitWarning = nil }
        .onChange(of: items.count) { _, count in workflow.clampSelection(rowCount: count) }
        .task(id: warmup) {
            guard let warmup, !Task.isCancelled, warmup == suggestionWarmup else { return }
            _ = try? await store.fetchNetwork(warmup.request, profile: warmup.profileID, space: store.space.id)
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
        guard !Task.isCancelled, let request = workflow.beginHistory(for: lookup) else { return }
        do {
            let rows = try await store.commandBarHistory(
                matching: request.lookup.query, profileID: request.lookup.profileID)
            if !Task.isCancelled { workflow.finishHistory(rows, request: request, current: lookup) }
        } catch {
            if !Task.isCancelled { workflow.finishHistory(nil, request: request, current: lookup) }
        }
    }

    private struct SuggestionWarmup: Equatable {
        let profileID: UUID
        let request: URLRequest
    }

    @MainActor private func suggest(_ request: CommandBarSession.SuggestionRequest?) async {
        guard !Task.isCancelled, request == suggestionRequest else { return }
        workflow.clearSuggestions()
        guard let request else { return }
        do {
            try await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, store.commandBarPresented, request == suggestionRequest else { return }
            let spaceID = store.space.id
            let (data, response) = try await store.fetchNetwork(
                URLRequest(url: request.url), profile: request.lookup.profileID, space: spaceID)
            guard response.statusCode == 200, data.count <= 1_048_576, store.space.id == spaceID else { return }
            guard !Task.isCancelled, store.commandBarPresented, request == suggestionRequest else { return }
            workflow.finishSuggestions(SearchSuggestions.parse(data), request: request, current: suggestionRequest)
        } catch {}
    }

    static func addsSplit(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.intersection([.command, .option, .control, .shift]) == .option
    }

    private func handleCommand(_ selector: Selector, modifiers: NSEvent.ModifierFlags) -> Bool {
        switch NSStringFromSelector(selector) {
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            if let item = workflow.selected(from: results(for: suggestionRequest)) {
                submit(item, addingSplit: Self.addsSplit(modifiers))
            }
        case "moveDown:":
            workflow.moveSelection(by: 1, rowCount: results(for: suggestionRequest).count)
        case "moveUp:":
            workflow.moveSelection(by: -1, rowCount: results(for: suggestionRequest).count)
        case "insertTab:":
            guard let item = workflow.selected(from: results(for: suggestionRequest)), case .provider = item else {
                return false
            }
            submit(item)
        case "deleteBackward:":
            guard query.isEmpty, provider != nil else { return false }
            workflow.clearProvider()
        default: return false
        }
        return true
    }

    private func submit(_ item: CommandBarResult, addingSplit: Bool = false) {
        let canNavigate: Bool
        if case .navigation = item { canNavigate = action.available } else { canNavigate = true }
        splitWarning = Self.submit(
            item, workflow: &workflow, store: store, canNavigate: canNavigate, addingSplit: addingSplit)
        if let splitWarning {
            NSAccessibility.post(
                element: NSApp, notification: .announcementRequested,
                userInfo: [.announcement: splitWarning, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    static func submit(
        _ item: CommandBarResult, workflow: inout CommandBarSession, store: AvenStore,
        canNavigate: Bool, addingSplit: Bool
    ) -> String? {
        let split = addingSplit || store.commandBarAddsSplit
        let submission = workflow.submit(item, canNavigate: canNavigate, addingSplit: split)
        if case .none = submission { return nil }
        if split && !store.canAddSplit {
            return store.selectedTab == nil
                ? "Open a page before creating a split."
                : "Split View is full (4 pages). Remove a pane to add another."
        }
        switch submission {
        case .none: break
        case .navigate(let text, let split): store.navigate(text, addingSplit: split)
        case .search(let text, let provider, let split): store.search(text, provider: provider, addingSplit: split)
        case .selectTab(let id, let split):
            if split { store.addTabToSplit(id) } else { store.selectTab(id) }
            store.commandBarPresented = false
        }
        return nil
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
        CommandBarResult.displayAddress(url)
    }

    @ViewBuilder private func icon(_ item: CommandBarResult, fallback: String) -> some View {
        switch item {
        case .tab(let tab), .closed(let tab): TabFavicon(tab: tab, store: store)
        case .history(let match): WebsiteFavicon(url: match.url, store: store)
        case .provider(let provider):
            if let url = provider.faviconURL {
                WebsiteFavicon(url: url, store: store, fallback: fallback)
            } else {
                Image(avenSymbol: fallback)
            }
        case .navigation:
            if case .page(let url) = NavigationInput.resolve(query) {
                WebsiteFavicon(url: url, store: store)
            } else {
                Image(avenSymbol: fallback)
            }
        case .suggestion: Image(avenSymbol: fallback)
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
                    Image(avenSymbol: "return", size: 10).foregroundStyle(secondaryText)
                }
            }.font(.system(size: 13)).padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: Self.rowHeight)
                .contentShape(Rectangle())
                .background(
                    Color.primary.opacity(index == selectedIndex ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(AvenButtonStyle(layout: .row))
            .environment(\.sidebarHoverEnabled, index != selectedIndex)
            .onHover { if $0 { workflow.selectedIndex = index } }
            .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
    }
}
