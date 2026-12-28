import AvenKit
import SwiftUI

/// Hover changes the Return target without pulling a partially visible row into view.
struct CommandBarSelection {
    var pointerAtSelection: CGPoint?
    var keyboardTarget: Int?
    // Scroll commands are consumed once. The selection can move again when
    // a delayed history response inserts rows above it.
    private(set) var selectedByKeyboard = false

    mutating func move(_ session: inout CommandBarSession, by offset: Int, rowCount: Int, pointer: CGPoint) {
        pointerAtSelection = pointer
        session.moveSelection(by: offset, rowCount: rowCount)
        selectedByKeyboard = rowCount > 0
        keyboardTarget = selectedByKeyboard ? session.selectedIndex : nil
    }

    mutating func hover(_ session: inout CommandBarSession, index: Int, pointer: CGPoint) {
        // A row arriving under a stationary pointer must not change the Return target.
        guard pointer != pointerAtSelection else { return }
        pointerAtSelection = pointer
        selectedByKeyboard = false
        keyboardTarget = nil
        session.selectedIndex = index
    }

    mutating func refresh(_ session: inout CommandBarSession, from previous: [CommandRow], in rows: [CommandRow]) {
        let index = session.selectedIndex
        session.retainSelection(from: previous, in: rows)
        if selectedByKeyboard, session.selectedIndex != index { keyboardTarget = session.selectedIndex }
    }
}

struct CommandBar: View {
    @ObservedObject var store: AvenStore
    var controller: () -> AvenWindowController? = { nil }
    var edit: (TabEdit) -> Void = { _ in }
    @State private var catalog: [CommandAction] = []
    @State private var completed: CommandDisplay?
    @State private var waitingForHistory = false
    @State private var tiles: [HistoryMatch] = []
    @State private var selection = CommandBarSelection()
    @State private var inputID = UUID()
    @State private var workflow = CommandBarSession()
    @State private var splitWarning: String?

    private var query: String { workflow.query }
    private var provider: SearchProvider? { workflow.provider }
    private var selectedIndex: Int { workflow.selectedIndex }
    private var allowsActions: Bool { provider == nil && !store.commandBarAddsSplit }
    private var commandsOnly: Bool { CommandRow.commandQuery(query, enabled: allowsActions) != nil }
    private var searchingFolios: Bool {
        FolioPane.available && !store.isPrivate && provider == nil && !commandsOnly
            && AvenStore.folioSearch(query) != nil
    }
    private var usesHistory: Bool { !store.isPrivate && provider == nil && !commandsOnly && !searchingFolios }
    private var retained: CommandDisplay? {
        guard waitingForHistory, usesHistory, completed?.canRetain(for: lookup) == true else { return nil }
        return completed
    }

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
        guard !commandsOnly, !searchingFolios,
            !FolioPane.available || store.matchingFolios(lookup.query, split: false).isEmpty,
            lookup.canRequestSuggestions(isPrivate: store.isPrivate),
            case .search = NavigationInput.resolve(lookup.query),
            let url = store.engine?.suggestionURL(for: lookup.query, profile: lookup.profileID.uuidString)
        else { return nil }
        return CommandBarSession.SuggestionRequest(lookup: lookup, url: url)
    }

    private var suggestionWarmup: SuggestionWarmup? {
        let profileID = store.commandProfileID
        guard store.commandBarPresented, !commandsOnly, !store.isPrivate,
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
        let input = NavigationInput.resolve(query)
        return workflow.results(
            tabs: store.commandBarTabs(matching: query), providers: store.commandBarProviders(matching: query),
            closed: store.commandBarClosedCandidates(matching: query), excluding: excludedURLs() + tiles.map(\.url),
            suggestions: request, history: store.isPrivate || query.isEmpty ? nil : lookup, ordering: .adaptive(input))
    }

    private func currentRows() -> [CommandRow] {
        let rows = CommandRow.rows(
            query: query, enabled: allowsActions, actions: catalog, destinations: results(for: suggestionRequest))
        guard FolioPane.available, provider == nil, !commandsOnly else { return rows }
        let matches = store.matchingFolios(query, split: store.commandBarAddsSplit)
        if searchingFolios || (store.commandBarAddsSplit && !query.isEmpty && !matches.isEmpty) {
            return Self.insertingFolios(matches, in: rows, first: true)
        }
        return Self.insertingFolios(matches, in: rows)
    }

    static func insertingFolios(_ matches: [FolioLibrary.Entry], in destinations: [CommandRow], first: Bool = false)
        -> [CommandRow]
    {
        var rows = destinations
        let folios = matches.map { CommandRow.folio($0.id, $0.name) }
        rows.removeAll {
            if case .destination(.tab(let tab)) = $0 { return matches.contains { $0.id == tab.folioID } }
            return false
        }
        let index =
            rows.firstIndex { row in
                switch row {
                case .destination(.navigation), .destination(.tab), .destination(.provider): false
                default: true
                }
            } ?? rows.endIndex
        rows.insert(contentsOf: folios, at: first ? 0 : index)
        return rows
    }

    private func publish() {
        waitingForHistory = false
        selection.pointerAtSelection = NSEvent.mouseLocation
        let rows = currentRows()
        if let completed, completed.lookup == lookup {
            selection.refresh(&workflow, from: completed.rows, in: rows)
        }
        completed = CommandDisplay(lookup: lookup, rows: rows, unavailable: workflow.historyUnavailable(for: lookup))
    }

    private func updateQuery(_ text: String) {
        guard text != query else { return }
        tiles = []
        selection = CommandBarSelection(pointerAtSelection: NSEvent.mouseLocation)
        workflow.query = text
        workflow.queryChanged()
        waitingForHistory = usesHistory && completed != nil
        if !usesHistory { completed = nil }
        splitWarning = nil
    }

    private func excludedURLs() -> [URL] {
        store.commandBarAddsSplit ? store.visibleTabIDs.compactMap { store.tab($0)?.url } : []
    }

    static func width(for windowWidth: CGFloat) -> CGFloat {
        min(max(0, windowWidth - 32), max(600, min(740, windowWidth * 0.64)))
    }

    static func resultsHeight(for windowHeight: CGFloat, rowCount: Int, hasTiles: Bool = false) -> CGFloat {
        let rows = CGFloat(max(1, rowCount))
        let contentHeight = rows * rowHeight + (rows - 1) * rowSpacing + 2 * resultsPadding
        return min(contentHeight, 384, max(0, windowHeight * 0.54 - (hasTiles ? 64 : 0)))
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
        let snapshot = retained
        let items = snapshot?.rows ?? currentRows()
        let historyUnavailable = snapshot?.unavailable ?? workflow.historyUnavailable(for: lookup)
        let displayedLookup = snapshot?.lookup ?? lookup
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
                        text: Binding(get: { query }, set: updateQuery),
                        placeholder: provider.map { "Search \($0.name)…" }
                            ?? (store.commandBarAddsSplit
                                ? "Add a Tab to Split View…" : "Search, enter URL, or type > for commands…"),
                        selectHistory: openHistory, command: handleCommand
                    )
                    .id(inputID)
                    if store.selectedTab != nil && !store.commandBarAddsSplit && !commandsOnly {
                        Text("⌥↩ Add to Split")
                            .font(.system(size: 11)).foregroundStyle(secondaryText)
                            .fixedSize()
                            .accessibilityLabel("Option Return: Add to Split View")
                    }
                }.padding(10).frame(minHeight: 66)
                if !tiles.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(tiles.enumerated()), id: \.element.id) { index, entry in
                            FrequentHistoryTile(entry: entry, store: store, number: index + 1) {
                                guard tiles.indices.contains(index), tiles[index] == entry else { return }
                                _ = openHistory(index)
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Most visited")
                }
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
                                row(item, index: index)
                                    .allowsHitTesting(snapshot == nil)
                                    .accessibilityHidden(snapshot != nil)
                                    .id(index)
                            }
                            if items.isEmpty {
                                Text(
                                    provider.map { "Enter a search for \($0.name)." }
                                        ?? (commandsOnly ? "No matching commands." : "Enter a web address or search.")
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
                    .frame(
                        height: Self.resultsHeight(
                            for: geometry.size.height, rowCount: rowCount, hasTiles: !tiles.isEmpty)
                    )
                    .onChange(of: displayedLookup) { scroll.scrollTo(0, anchor: .top) }
                    .onChange(of: selection.keyboardTarget) { _, target in
                        guard let target else { return }
                        selection.keyboardTarget = nil
                        if target == selectedIndex, items.indices.contains(target) { scroll.scrollTo(target) }
                    }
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
            selection.pointerAtSelection = NSEvent.mouseLocation
            catalog = controller()?.commandActions() ?? []
            if store.commandBarEditsCurrentTab { updateQuery(store.selectedTab?.url.absoluteString ?? "") }
        }
        .onChange(of: store.profilePreferences(store.commandProfileID).searchProviders) { _, providers in
            workflow.retireMissingProvider(in: providers)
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
        guard usesHistory, !Task.isCancelled, let request = workflow.beginHistory(for: lookup) else { return }
        if completed == nil { publish() }
        do {
            let rows = try await store.commandBarHistory(
                matching: request.lookup.query, profileID: request.lookup.profileID)
            if !Task.isCancelled { workflow.finishHistory(rows, request: request, current: lookup) }
        } catch {
            if !Task.isCancelled { workflow.finishHistory(nil, request: request, current: lookup) }
        }
        if !Task.isCancelled, request.lookup == lookup {
            tiles = workflow.mostVisited(for: lookup, excluding: excludedURLs())
            publish()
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
            if retained == nil { publish() }
        } catch {}
    }

    static func historyIndex(_ binding: ShortcutBinding) -> Int? {
        guard binding.flags == .command, binding.key.count == 1,
            let number = Int(binding.key), (1...5).contains(number)
        else { return nil }
        return number - 1
    }

    private func openHistory(_ index: Int) -> Bool {
        guard store.commandBarPresented, query.isEmpty, usesHistory, tiles.indices.contains(index),
            completed?.lookup == lookup, store.isProfileAccessible(lookup.profileID),
            !store.isSpaceLocked(store.space.id)
        else { return false }
        submit(.history(tiles[index]))
        return true
    }

    static func addsSplit(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.intersection([.command, .option, .control, .shift]) == .option
    }

    private func handleCommand(_ selector: Selector, modifiers: NSEvent.ModifierFlags) -> Bool {
        let rows = currentRows()
        let selected = rows.indices.contains(selectedIndex) ? rows[selectedIndex] : nil
        switch NSStringFromSelector(selector) {
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            guard let selected else { return true }
            switch selected {
            case .folio(let id, _): submitFolio(id, addingSplit: Self.addsSplit(modifiers))
            case .destination(let item): submit(item, addingSplit: Self.addsSplit(modifiers))
            case .action(let action): run(action)
            case .browse(let text): updateQuery(">" + text)
            }
        case "moveDown:", "moveUp:":
            if retained != nil { publish() }
            selection.move(
                &workflow, by: NSStringFromSelector(selector) == "moveDown:" ? 1 : -1,
                rowCount: rows.count, pointer: NSEvent.mouseLocation)
        case "insertTab:":
            guard let provider = CommandRow.providerForTab(selected, rows: rows, input: NavigationInput.resolve(query))
            else {
                return false
            }
            submit(.provider(provider))
        case "deleteBackward:":
            guard query.isEmpty, provider != nil else { return false }
            workflow.clearProvider()
        default: return false
        }
        return true
    }

    private func submitFolio(_ id: UUID, addingSplit: Bool = false) {
        let split = addingSplit || store.commandBarAddsSplit
        if split && !store.canAddSplit {
            splitWarning =
                store.selectedTab == nil
                ? "Open a page before creating a split." : "Split View is full (4 pages). Remove a pane to add another."
        } else if !store.openFolio(id, split: split) {
            splitWarning = "This Folio is unavailable."
        }
    }

    private func submit(_ item: CommandBarResult, addingSplit: Bool = false) {
        if workflow.retireMissingProvider(in: store.profilePreferences(store.commandProfileID).searchProviders) {
            return
        }
        if case .provider = item {
            tiles = []
            completed = nil
            waitingForHistory = false
        }
        let canNavigate: Bool
        if case .navigation = item { canNavigate = action.available } else { canNavigate = true }
        splitWarning = Self.submit(
            item, workflow: &workflow, store: store, canNavigate: canNavigate, addingSplit: addingSplit)
        if let splitWarning {
            NSAccessibility.post(
                element: NSApplication.shared, notification: .announcementRequested,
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

    private func run(_ action: CommandAction) {
        guard let owner = controller(), store.commandBarPresented, retained == nil,
            !store.isSpaceLocked(store.space.id)
        else { return }
        catalog = owner.commandActions()
        guard currentRows().contains(.action(action)), action.unavailable == nil else { return }
        switch action.target {
        case .command(.newTab), .command(.openLocation), .command(.addSplit):
            let editing = action.target == .command(.openLocation)
            store.showCommandBar(editCurrent: editing, addingSplit: action.target == .command(.addSplit))
            workflow = CommandBarSession()
            tiles = []
            completed = nil
            waitingForHistory = false
            splitWarning = nil
            if store.commandBarEditsCurrentTab { updateQuery(store.selectedTab?.url.absoluteString ?? "") }
            inputID = UUID()
        default:
            let profile = store.commandProfileID
            let space = store.space.id
            let tab = store.selectedTab?.id
            store.commandBarPresented = false
            DispatchQueue.main.async {
                guard !store.commandBarPresented, store.space.id == space, store.selectedTab?.id == tab else { return }
                owner.performAction(action, profile: profile, edit: edit)
            }
        }
    }

    @ViewBuilder private func row(_ item: CommandRow, index: Int) -> some View {
        switch item {
        case .folio(let id, let title):
            result(
                nil, title: title, subtitle: store.commandBarAddsSplit ? "Folio · Add to Split" : "Folio",
                symbol: "doc.text", index: index
            ) { submitFolio(id) }
        case .destination(let item):
            destinationRow(item, index: index)
        case .browse(let text):
            result(
                nil, title: text.isEmpty ? "Browse Commands" : "Show All Matching Commands",
                subtitle: ">", symbol: "keyboard", index: index
            ) { updateQuery(">" + text) }
        case .action(let entry):
            result(
                nil, title: entry.title, detail: entry.unavailable, subtitle: entry.shortcut ?? entry.category,
                symbol: entry.symbol, index: index
            ) { run(entry) }
            .disabled(entry.unavailable != nil)
        }
    }

    @ViewBuilder private func destinationRow(_ item: CommandBarResult, index: Int) -> some View {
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
                item, title: tab.displayTitle, detail: tab.folderID.map { store.space.folderLabel($0) },
                subtitle: store.commandBarAddsSplit ? "Add to Split" : "Switch to Tab",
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
        _ item: CommandBarResult?, title: String, detail: String? = nil, subtitle: String, symbol: String,
        index: Int, action: @escaping () -> Void
    )
        -> some View
    {
        let rendered = lookup
        return Button {
            guard lookup == rendered, retained == nil else { return }
            action()
        } label: {
            HStack(spacing: 12) {
                Group {
                    if let item { icon(item, fallback: symbol) } else { Image(avenSymbol: symbol) }
                }.frame(width: 20, height: 20).foregroundStyle(secondaryText)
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
            .onContinuousHover { phase in
                guard case .active = phase, retained == nil, lookup == rendered, index != selectedIndex else { return }
                selection.hover(&workflow, index: index, pointer: NSEvent.mouseLocation)
            }
            .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
    }
}

private struct FrequentHistoryTile: View {
    let entry: HistoryMatch
    let store: AvenStore
    let number: Int
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            WebsiteFavicon(url: entry.url, store: store, size: 24)
                .frame(maxWidth: .infinity).frame(height: 52)
                .overlay(alignment: .topTrailing) {
                    Text("⌘\(number)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary).padding(6)
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(AvenButtonStyle(layout: .row, radius: 12, hoverOpacity: 0))
        .background { EssentialTileSurface(selected: false, hovered: hovered, colors: []) }
        .onHover { hovered = $0 }
        .help("\(entry.displayTitle)\n\(CommandBar.displayAddress(entry.url))")
        .accessibilityLabel("\(entry.displayTitle), Command \(number)")
        .accessibilityHint(CommandBar.displayAddress(entry.url))
    }
}
