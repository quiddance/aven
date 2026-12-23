import AvenCore
import SwiftUI

#if os(iOS)
    import UIKit
#endif

package struct CommandBar: View {
    package struct Context {
        package let space: AvenSpace
        package let profile: UUID
        package let selectedTab: AvenTab?
        package let visibleTabIDs: [UUID]
        package let isPrivate: Bool
        package let editingCurrent: Bool
        package let addingSplit: Bool
        package let providers: [SearchProvider]
        package let archive: [ArchivedTab]
        let liveGlanceArchiveIDs: Set<UUID>

        package init(
            space: AvenSpace, profile: UUID, selectedTab: AvenTab?, visibleTabIDs: [UUID], isPrivate: Bool,
            editingCurrent: Bool, addingSplit: Bool, providers: [SearchProvider], archive: [ArchivedTab],
            liveGlanceArchiveIDs: Set<UUID> = []
        ) {
            self.space = space
            self.profile = profile
            self.selectedTab = selectedTab
            self.visibleTabIDs = visibleTabIDs
            self.isPrivate = isPrivate
            self.editingCurrent = editingCurrent
            self.addingSplit = addingSplit
            self.providers = providers
            self.archive = archive
            self.liveGlanceArchiveIDs = liveGlanceArchiveIDs
        }
    }

    let context: Context
    let resolve: (String) -> NavigationInput?
    let suggestionURL: (String, UUID) -> URL?
    let history: (String, UUID) async throws -> [HistoryMatch]
    let consume: (CommandBarSession.Submission) -> String?
    let dismiss: () -> Void
    let restoreGlance: ((UUID, Bool) -> String?)?
    let makeIcon: (CommandBarResult, String, String) -> AnyView
    let makeBadge: (SearchProvider, @escaping () -> Void) -> AnyView

    package init(
        context: Context, resolve: @escaping (String) -> NavigationInput?,
        suggestionURL: @escaping (String, UUID) -> URL? = { _, _ in nil },
        history: @escaping (String, UUID) async throws -> [HistoryMatch] = { _, _ in [] },
        consume: @escaping (CommandBarSession.Submission) -> String?, dismiss: @escaping () -> Void,
        restoreGlance: ((UUID, Bool) -> String?)? = nil,
        icon: @escaping (CommandBarResult, String, String) -> AnyView = { _, fallback, _ in
            AnyView(Image(systemName: fallback))
        },
        badge: @escaping (SearchProvider, @escaping () -> Void) -> AnyView = { provider, clear in
            AnyView(
                Button(provider.name, systemImage: "xmark.circle", action: clear)
                    .frame(minHeight: 44).accessibilityLabel("Stop searching with \(provider.name)"))
        }
    ) {
        self.context = context
        self.resolve = resolve
        self.suggestionURL = suggestionURL
        self.history = history
        self.consume = consume
        self.dismiss = dismiss
        self.restoreGlance = restoreGlance
        makeIcon = icon
        makeBadge = badge
    }

    @State private var workflow = CommandBarSession()
    @State private var suggestionSession: (profileID: UUID, session: URLSession)?

    #if os(iOS)
        @FocusState private var focused: Bool
        @State private var validation: String?
        @State private var nativeEditor: UITextField?
        @State private var keyboardResult: (query: String, result: CommandBarResult)?
    #endif

    private var query: String { workflow.query }
    private var provider: SearchProvider? { workflow.provider }
    private var historyUnavailable: Bool { !context.isPrivate && workflow.historyUnavailable(for: lookup) }
    private let secondaryText = Color.primary.opacity(0.72)
    private static let rowHeight: CGFloat = 43
    private static let rowSpacing: CGFloat = 3
    private static let resultsPadding: CGFloat = 8
    private var hasQuery: Bool { workflow.hasQuery }
    private var lookup: CommandBarSession.Lookup {
        workflow.lookup(profileID: context.profile, addingSplit: context.addingSplit)
    }

    private var suggestionRequest: CommandBarSession.SuggestionRequest? {
        let lookup = lookup
        guard lookup.canRequestSuggestions(isPrivate: context.isPrivate),
            case .search = resolve(lookup.query),
            let url = suggestionURL(lookup.query, lookup.profileID)
        else { return nil }
        return CommandBarSession.SuggestionRequest(lookup: lookup, url: url)
    }

    private var suggestionWarmup: SuggestionWarmup? {
        let profileID = context.profile
        guard !context.isPrivate,
            let url = suggestionURL("", profileID),
            let request = Self.suggestionWarmupRequest(for: url)
        else { return nil }
        return SuggestionWarmup(profileID: profileID, request: request)
    }

    package static func suggestionWarmupRequest(for endpoint: URL) -> URLRequest? {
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
        let input = resolve(query)
        return workflow.results(
            tabs: CommandBarResult.openTabs(
                matching: query, in: context.space, excluding: context.selectedTab?.id,
                splitTabIDs: context.addingSplit ? context.visibleTabIDs : []),
            providers: CommandBarResult.providers(matching: query, from: context.providers),
            closed: CommandBarResult.closedTabCandidates(
                matching: query, in: context.archive, profileID: context.profile),
            excluding: excludedURLs(), suggestions: request, history: context.isPrivate ? nil : lookup,
            ordering: .adaptive(input))
    }

    private func excludedURLs() -> [URL] {
        context.addingSplit
            ? context.space.tabs.filter { context.visibleTabIDs.contains($0.id) }.map(\.url) : []
    }

    package static func width(for windowWidth: CGFloat) -> CGFloat {
        min(max(0, windowWidth - 32), max(600, min(740, windowWidth * 0.64)))
    }

    package static func resultsHeight(for windowHeight: CGFloat, rowCount: Int) -> CGFloat {
        let rows = CGFloat(max(1, rowCount))
        let contentHeight = rows * rowHeight + (rows - 1) * rowSpacing + 2 * resultsPadding
        return min(contentHeight, 384, max(0, windowHeight * 0.54))
    }

    private var action: (title: String, symbol: String, available: Bool) {
        if let provider { return ("Search \(provider.name)", "magnifyingglass", hasQuery) }
        switch resolve(query) {
        case .search: return ("Search the Web", "magnifyingglass", true)
        case .page: return ("Open URL", "arrow.up.right", true)
        case .application(_, let handler):
            return ("Open in \(handler.deletingPathExtension().lastPathComponent)", "arrow.up.right", true)
        case nil: return ("Cannot Open Address", "exclamationmark.circle", false)
        }
    }

    package var body: some View {
        let request = suggestionRequest
        let warmup = suggestionWarmup
        let items = results(for: request)
        Group {
            #if os(macOS)
                GeometryReader { geometry in
                    let rowCount = max(1, items.count) + (historyUnavailable ? 1 : 0)
                    VStack(spacing: 0) {
                        entry
                        Divider().opacity(0.5)
                        resultsList(items).frame(
                            height: Self.resultsHeight(for: geometry.size.height, rowCount: rowCount))
                    }
                    .frame(width: Self.width(for: geometry.size.width))
                    .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 28, y: 12)
                    .padding(.top, max(32, geometry.size.height * 0.24))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            #else
                VStack(spacing: 0) {
                    entry
                    if let validation {
                        Text(validation).font(.footnote).foregroundStyle(.red).padding(.bottom, 8)
                    }
                    Divider()
                    resultsList(items)
                }
                .padding()
                .presentationDetents([.medium, .large])
                .task { focused = true }
            #endif
        }
        .onAppear {
            if context.editingCurrent { workflow.query = context.selectedTab?.url.absoluteString ?? "" }
        }
        .onDisappear {
            suggestionSession?.session.invalidateAndCancel()
            suggestionSession = nil
        }
        .onChange(of: query) {
            workflow.queryChanged()
            #if os(iOS)
                validation = nil
                keyboardResult = nil
            #endif
        }
        .onChange(of: items.count) { _, count in workflow.clampSelection(rowCount: count) }
        .task(id: warmup) {
            guard let warmup, !Task.isCancelled, warmup == suggestionWarmup else { return }
            let session = session(for: warmup.profileID)
            _ = try? await session.data(for: warmup.request, delegate: SuggestionRequestDelegate())
        }
        .task(id: request) {
            await suggest(request)
        }
        .task(id: lookup) {
            await loadHistory()
        }
        .accessibilityAddTraits(.isModal)
    }

    private var placeholder: String {
        if let provider { return "Search \(provider.name)…" }
        return context.addingSplit ? "Add a Tab to Split View…" : "Search or Enter URL…"
    }

    private var entry: some View {
        HStack(spacing: 10) {
            if let provider {
                makeBadge(provider) { workflow.clearProvider() }
            } else {
                Image(systemName: "magnifyingglass").foregroundStyle(secondaryText).padding(.leading, 6)
                    .accessibilityHidden(true)
            }
            #if os(macOS)
                CommandBarInput(text: $workflow.query, placeholder: placeholder, command: handleCommand)
            #else
                TextField(placeholder, text: $workflow.query)
                    .accessibilityIdentifier("address-input")
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) {
                        notification in
                        if UIDevice.current.userInterfaceIdiom == .pad,
                            let field = notification.object as? UITextField
                        {
                            nativeEditor = field
                        }
                    }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard UIDevice.current.userInterfaceIdiom == .pad, press.modifiers.isEmpty,
                            nativeEditor?.isFirstResponder == true, nativeEditor?.markedTextRange == nil
                        else { return .ignored }
                        let items = results(for: suggestionRequest)
                        return keyboardMove(press.key == .downArrow ? 1 : -1, in: items) ? .handled : .ignored
                    }
                    .onSubmit {
                        let items = results(for: suggestionRequest)
                        submit(highlightedIndex(in: items).map { items[$0] } ?? .navigation)
                    }
                Button("Go") { submit(.navigation) }
                    .accessibilityIdentifier("Submit Address").disabled(!hasQuery)
                    .frame(minWidth: 44, minHeight: 44)
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                    .frame(minHeight: 44)
            #endif
        }.padding(10).frame(minHeight: 66)
    }

    private func highlightedIndex(in items: [CommandBarResult]) -> Int? {
        #if os(iOS)
            guard let keyboardResult, keyboardResult.query == query else { return nil }
            return items.firstIndex { item in
                switch (item, keyboardResult.result) {
                case (.tab(let first), .tab(let second)), (.closed(let first), .closed(let second)):
                    first.id == second.id
                default:
                    item == keyboardResult.result
                }
            }
        #else
            return workflow.selectedIndex
        #endif
    }

    #if os(iOS)
        private func keyboardMove(_ offset: Int, in items: [CommandBarResult]) -> Bool {
            let available = items.filter { $0 != .navigation || action.available }
            guard !available.isEmpty else { return false }
            // Down skips the implicit Go action only when it leads the list.
            let current = highlightedIndex(in: available) ?? (available.first == .navigation ? 0 : nil)
            let next = current.map { min(max($0 + offset, 0), available.count - 1) } ?? 0
            keyboardResult = (query, available[next])
            return true
        }
    #endif

    private func resultsList(_ items: [CommandBarResult]) -> some View {
        let highlight = highlightedIndex(in: items)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: Self.rowSpacing) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        row(item, index: index, highlighted: index == highlight).id(index)
                    }
                    if items.isEmpty {
                        Text(provider.map { "Enter a search for \($0.name)." } ?? "Enter a web address or search.")
                            #if os(macOS)
                                .font(.system(size: 12))
                            #else
                                .font(.caption)
                            #endif
                            .foregroundStyle(secondaryText)
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: Self.rowHeight)
                    }
                    if historyUnavailable {
                        Text("Browsing history is temporarily unavailable.")
                            .font(.system(size: 11)).foregroundStyle(secondaryText)
                            .padding(.horizontal, 8).frame(height: Self.rowHeight)
                    }
                }.padding(Self.resultsPadding)
            }
            .onChange(of: highlight) { _, index in
                if let index { scroll.scrollTo(index) }
            }
            #if os(iOS)
                .onChange(of: items) { _, rows in
                    if highlightedIndex(in: rows) == nil { keyboardResult = nil }
                }
            #endif
        }
    }

    @MainActor private func loadHistory() async {
        guard !Task.isCancelled, !context.isPrivate, let request = workflow.beginHistory(for: lookup) else {
            return
        }
        do {
            let rows = try await history(request.lookup.query, request.lookup.profileID)
            if !Task.isCancelled { workflow.finishHistory(rows, request: request, current: lookup) }
        } catch {
            if !Task.isCancelled { workflow.finishHistory(nil, request: request, current: lookup) }
        }
    }

    private struct SuggestionWarmup: Equatable {
        let profileID: UUID
        let request: URLRequest
    }

    private final class SuggestionRequestDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    @MainActor private func suggest(_ request: CommandBarSession.SuggestionRequest?) async {
        guard !Task.isCancelled, request == suggestionRequest else { return }
        workflow.clearSuggestions()
        guard let request else { return }
        do {
            try await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, request == suggestionRequest else { return }
            let session = session(for: request.lookup.profileID)
            var urlRequest = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData)
            urlRequest.httpShouldHandleCookies = false
            let (bytes, response) = try await session.bytes(for: urlRequest, delegate: SuggestionRequestDelegate())
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                response.expectedContentLength <= 1_048_576
            else { return }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 1_048_576, !Task.isCancelled else { return }
                data.append(byte)
            }
            guard !Task.isCancelled, request == suggestionRequest else { return }
            workflow.finishSuggestions(SearchSuggestions.parse(data), request: request, current: suggestionRequest)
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

    #if os(macOS)
        private func handleCommand(_ selector: Selector) -> Bool {
            switch NSStringFromSelector(selector) {
            case "insertNewline:":
                if let item = workflow.selected(from: results(for: suggestionRequest)) { submit(item) }
            case "moveDown:":
                workflow.moveSelection(by: 1, rowCount: results(for: suggestionRequest).count)
            case "moveUp:":
                workflow.moveSelection(by: -1, rowCount: results(for: suggestionRequest).count)
            case "insertTab:":
                let items = results(for: suggestionRequest)
                guard let provider = workflow.selected(from: items)?.providerForTab(in: items, input: resolve(query))
                else { return false }
                submit(.provider(provider))
            case "deleteBackward:":
                guard query.isEmpty, provider != nil else { return false }
                workflow.clearProvider()
            default: return false
            }
            return true
        }

    #endif

    private func liveGlanceArchiveID(for tab: AvenTab) -> UUID? {
        context.archive.first { $0.tab.id == tab.id && context.liveGlanceArchiveIDs.contains($0.id) }?.id
    }

    private func submit(_ item: CommandBarResult) {
        #if os(iOS)
            if case .closed(let tab) = item, let id = liveGlanceArchiveID(for: tab), let restoreGlance {
                validation = restoreGlance(id, context.addingSplit)
                return
            }
        #endif
        let canNavigate: Bool
        if case .navigation = item {
            canNavigate = action.available && hasQuery
        } else {
            canNavigate = true
        }
        let submission = workflow.submit(item, canNavigate: canNavigate, addingSplit: context.addingSplit)
        #if os(iOS)
            if case .navigation = item, hasQuery, !canNavigate {
                validation = "Enter a valid web address or search."
                return
            }
            validation = consume(submission)
        #else
            _ = consume(submission)
        #endif
    }

    @ViewBuilder private func row(_ item: CommandBarResult, index: Int, highlighted: Bool) -> some View {
        switch item {
        case .provider(let provider):
            #if os(macOS)
                let subtitle = "Press Tab to search"
            #else
                let subtitle = "Search with Provider"
            #endif
            result(
                item, title: provider.name, subtitle: subtitle, symbol: "magnifyingglass", index: index,
                highlighted: highlighted
            ) {
                submit(item)
            }
        case .navigation:
            result(
                item, title: query, subtitle: action.title, symbol: action.symbol, index: index,
                highlighted: highlighted
            ) { submit(item) }
            .disabled(!action.available)
        case .tab(let tab):
            result(
                item, title: tab.displayTitle, subtitle: context.addingSplit ? "Add to Split" : "Switch to Tab",
                symbol: "globe", index: index, highlighted: highlighted
            ) {
                submit(item)
            }
        case .history(let match):
            result(
                item, title: match.displayTitle, detail: Self.displayAddress(match.url), subtitle: "History",
                symbol: "clock", index: index, highlighted: highlighted
            ) { submit(item) }
            .accessibilityIdentifier("command-history-result")
        case .closed(let tab):
            result(
                item, title: tab.displayTitle, detail: Self.displayAddress(tab.url),
                subtitle: liveGlanceArchiveID(for: tab) == nil ? "Closed Tab" : "Restore Glance",
                symbol: "clock", index: index, highlighted: highlighted
            ) { submit(item) }
        case .suggestion(let text):
            result(
                item, title: text, subtitle: "Search", symbol: "magnifyingglass", index: index, highlighted: highlighted
            ) { submit(item) }
        }
    }

    package static func displayAddress(_ url: URL) -> String {
        CommandBarResult.displayAddress(url)
    }

    private func result(
        _ item: CommandBarResult, title: String, detail: String? = nil, subtitle: String, symbol: String,
        index: Int, highlighted: Bool, action: @escaping () -> Void
    )
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 12) {
                makeIcon(item, symbol, query).frame(width: 20, height: 20).foregroundStyle(secondaryText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(1)
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(secondaryText).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(secondaryText)
                if highlighted {
                    Image(systemName: "return")
                        .font(.system(size: 10))
                        .foregroundStyle(secondaryText)
                        .accessibilityHidden(true)
                }
            }
            #if os(macOS)
                .font(.system(size: 13)).padding(.horizontal, 12).frame(maxWidth: .infinity).frame(
                    height: Self.rowHeight)
            #else
                .font(.subheadline).padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
            #endif
            .contentShape(Rectangle())
            #if os(macOS)
                .background(
                    Color.primary.opacity(highlighted ? 0.11 : 0),
                    in: RoundedRectangle(cornerRadius: 8))
            #endif
        }
        .buttonStyle(AvenButtonStyle(layout: .row))
        #if os(macOS)
            .environment(\.sidebarHoverEnabled, !highlighted)
            .onHover { if $0 { workflow.selectedIndex = index } }
        #else
            .browserKeyboardOutline(highlighted)
        #endif
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}
