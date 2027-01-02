import AvenCore
import Foundation

private enum ResultKind: Int32 {
    case provider, navigation, openTab, closedTab, history, suggestion, action, browse, frequent, folio
}

enum DesktopCommandSubmission: Int32 {
    case none, provider, navigate, selectTab, newDocument, action, browse, navigateNewTab
}

private enum SplitSubmission: Int32 {
    case none, provider, committed
}

private struct CommandRow {
    let kind: ResultKind
    var id = ""
    let title: String
    var detail = ""
    let action: String
    var enabled = true

    func visit(_ visitor: CommandBarVisitor, context: UnsafeMutableRawPointer?, selected: Bool) {
        id.withCString { id in
            title.withCString { title in
                detail.withCString { detail in
                    action.withCString { action in
                        visitor(context, kind.rawValue, id, title, detail, action, selected ? 1 : 0, enabled ? 1 : 0)
                    }
                }
            }
        }
    }
}

public typealias CommandBarVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, Int32, Int32
    ) -> Void

public typealias CommandBarDecorationVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<UInt8>?, Int32
    ) -> Void

/// Presentation only. IDs are local to one session and lookup, never submission credentials.
struct DesktopCommandRows: Equatable, Sendable {
    enum Target: Hashable, Sendable {
        case provider(UUID), navigation, openTab(UUID), closedTab(UUID), history(URL), suggestion(String)
        case action(CommandAction.Target), browse, newDocument, frequent(URL), folio(UUID, generation: UUID?)
    }

    struct Row: Identifiable, Equatable, Sendable {
        struct ID: Hashable, Sendable {
            fileprivate let scope: UUID
            let target: Target
        }

        let id: ID
        let title: String
        let detail: String
        let hint: String
        let enabled: Bool
        let selected: Bool
    }

    let list: [Row]
    let frequent: [Row]
}

final class DesktopCommandBar {
    private static let historyLimit = 20
    private static let countedHistoryLimit = 512 + 64
    private static let nativeSearchRowID = "native-search"

    private weak var workspace: DesktopWorkspace?
    private weak var privateWindow: DesktopPrivateWindow?
    private let isPrivate: Bool
    private let child: UUID?
    private let spaceID: UUID
    private let profileID: UUID
    private let editTabID: UUID?
    private let initialContextRevision: UInt64
    private let splitContextRevision: UInt64?
    private let scopedSplitPolicy: Bool
    private let splitAnchor: UUID?
    private let initialSplit: AvenSplit?
    private var workflow = CommandBarSession()
    private var shownResults: [CommandCatalogRow] = []
    // The horizontal strip follows all list indices in the snapshot ABI.
    // It never participates in arrow selection, implicit Return or provider Tab.
    private var shownFrequent: [HistoryMatch] = []
    private var listCount: Int { shownResults.count + (shownNewDocument ? 1 : 0) }

    private func frequent(at index: Int) -> HistoryMatch? {
        guard index >= listCount, shownFrequent.indices.contains(index - listCount) else { return nil }
        return shownFrequent[index - listCount]
    }

    private var projectionScope: (lookup: CommandBarSession.Lookup, id: UUID)?
    private var shownLookup: CommandBarSession.Lookup?
    private var catalog: DesktopCommandCatalog?
    private var actionsAllowed: Bool { catalog != nil && !addingSplit && workflow.provider == nil }
    var commandsOnly: Bool {
        CommandCatalogRow.commandQuery(workflow.query, enabled: actionsAllowed) != nil
    }

    func configureCatalog(_ capabilities: DesktopCommandCatalog) -> Bool {
        guard !visiting, !addingSplit, capabilities.isSubset(of: [.all, .detached]), current() != nil else {
            return false
        }
        if capabilities != catalog {
            catalog = capabilities
            clearHistory()
            shownRevision = nil
        }
        return true
    }

    // Opt in only when the host has a native editor and a typed Folio destination.
    // Keep the MainActor Library off the synchronous, nonisolated visitor path.
    private var foliosEnabled = false
    private var folioTitles: [(id: UUID, name: String)] = []
    private var folioGenerations: [UUID: UUID] = [:]
    private var folioLookup: CommandBarSession.Lookup?
    private var hasFolioMatches = false
    private var searchingFolios: Bool {
        foliosEnabled && workflow.provider == nil && FolioSearch.prefix(workflow.query) != nil
    }
    var localOnly: Bool { commandsOnly || searchingFolios }

    #if AVEN_DESKTOP_FOLIO
        @MainActor
        func refreshFolios() -> Bool {
            guard !visiting, !isPrivate else { return false }
            foliosEnabled = true
            folioTitles = []
            folioGenerations = [:]
            folioLookup = nil
            hasFolioMatches = false
            guard workflow.provider == nil, !commandsOnly, addingSplit || !workflow.query.isEmpty,
                revisions?.context == initialContextRevision, let space = current()?.space,
                let library = workspace?.folioTabLibrary(in: child)
            else { return true }
            let visible = Set(space.visibleTabIDs)
            let documents = Set(space.tabs.compactMap { visible.contains($0.id) ? $0.folioID : nil })
            let matches = library.matchingFolios(workflow.query, split: addingSplit, visible: documents)
            for entry in matches where !entry.name.utf8.contains(0) && folioGenerations[entry.id] == nil {
                guard workspace?.permitsFolioTab(entry, in: child) == true else { continue }
                folioTitles.append((entry.id, entry.name))
                folioGenerations[entry.id] = library.generation(entry.id)
            }
            folioLookup = lookup
            // A title can still be private when its writer belongs to another window.
            // Add Split hides visible documents from results only. Their titles
            // must get the same suggestion suppression as a normal lookup.
            hasFolioMatches =
                !matches.isEmpty
                || (addingSplit && !library.matchingFolios(workflow.query, split: false, visible: []).isEmpty)
            if hasFolioMatches || searchingFolios { clearSuggestions() }
            return true
        }
    #endif

    private var shownRevision: UInt64?
    private var visiting = false
    private var newDocumentEnabled = false
    private var shownNewDocument = false
    private var historyContextRevision: UInt64?
    private var pendingHistory: (token: UUID, request: CommandBarSession.HistoryRequest)?

    fileprivate struct NativeSearch: Equatable {
        let query: String
        let revision: UInt64
        let state: Int32
        let suggestions: Bool
        let epoch: UInt64
        let urls: [String: URL]
    }

    private var nativeSearchEnabled = false
    private var nativeSuggestionsEnabled = false
    private var nativeEpoch: UInt64?
    private var nativeContextRevision: UInt64?
    private var nativeSearch: NativeSearch?
    private var pendingSuggestions: (token: UUID, lookup: CommandBarSession.Lookup, revision: UInt64)?
    private var suggestions: (request: CommandBarSession.SuggestionRequest, revision: UInt64)?

    init?(
        workspace: DesktopWorkspace? = nil, child: UUID? = nil, privateWindow: DesktopPrivateWindow? = nil,
        editCurrent: Bool, addingSplit: Bool = false, scopedSplitPolicy: Bool = false
    ) {
        guard let snapshot = privateWindow?.snapshot ?? workspace?.commandSnapshot(in: child),
            let revisions = privateWindow?.commandRevisions ?? workspace?.commandRevisions(in: child),
            let index = snapshot.spaceIndex(snapshot.selectedSpaceID)
        else {
            return nil
        }
        self.workspace = workspace
        self.privateWindow = privateWindow
        self.isPrivate = privateWindow != nil
        self.child = child
        let space = snapshot.spaces[index]
        let tab = space.selectedTabID.flatMap { selected in space.tabs.first { $0.id == selected } }
        if addingSplit {
            let visible = space.visibleTabIDs
            guard !visible.isEmpty, visible.count < SplitLayout.limit,
                space.tabs.filter({ visible.contains($0.id) }).allSatisfy({
                    snapshot.permitsDesktopSplitPane($0, in: space)
                })
            else { return nil }
        }
        self.scopedSplitPolicy = scopedSplitPolicy
        initialContextRevision = revisions.context
        splitAnchor = space.selectedTabID
        initialSplit = space.activeSplit
        if scopedSplitPolicy {
            guard addingSplit, let workspace, let selected = space.selectedTabID,
                (try? workspace.validateSplitCommand(
                    in: child, space: space.id, selected: selected, split: space.activeSplit)) != nil
            else { return nil }
        }
        spaceID = space.id
        let editCurrent = editCurrent && tab?.folioID == nil
        editTabID = editCurrent ? tab?.id : nil
        profileID = (editCurrent ? tab?.profileID : nil) ?? space.profileID
        splitContextRevision = addingSplit ? revisions.context : nil
        if editCurrent, let tab { workflow.query = tab.url.absoluteString }
    }

    var providerName: String? {
        guard let provider = workflow.provider, revisions != nil,
            current()?.preferences.searchProviders.contains(provider) == true
        else { return nil }
        return provider.name
    }
    private var revisions: DesktopWorkspace.Revisions? {
        isPrivate ? privateWindow?.commandRevisions : workspace?.commandRevisions(in: child)
    }
    private var addingSplit: Bool { splitContextRevision != nil }

    private var lookup: CommandBarSession.Lookup {
        workflow.lookup(profileID: profileID, addingSplit: addingSplit)
    }

    func setQuery(_ query: String) {
        guard !visiting, query != workflow.query else { return }
        replaceQuery(query)
    }

    /// A committed editor replacement can preserve canonical equality but change the submitted bytes.
    func setEditorQuery(_ query: String) {
        guard !visiting, !query.utf8.elementsEqual(workflow.query.utf8) else { return }
        replaceQuery(query)
    }

    // Every lookup replacement invalidates editor bindings, including a change back to the same text.
    private(set) var editorLookup = UUID()

    var acceptsEditorInput: Bool {
        guard !visiting, !isPrivate, !addingSplit, let workspace, !workspace.visiting,
            revisions?.context == initialContextRevision, workspace.spaceIsAccessible(spaceID),
            workspace.profileIsAccessible(profileID), current() != nil
        else { return false }
        return true
    }

    func commitEditorQuery(_ query: String) -> UUID? {
        guard acceptsEditorInput, !query.utf8.contains(0) else { return nil }
        setEditorQuery(query)
        shownRevision = nil
        return editorLookup
    }

    private func replaceQuery(_ query: String) {
        editorLookup = UUID()
        workflow.query = query
        projectionScope = nil
        shownLookup = nil
        workflow.queryChanged()
        invalidateNativeSearch()
        clearSuggestions()
        pendingHistory = nil
        shownFrequent = []
        historyContextRevision = nil
        shownRevision = nil
    }

    func clearProvider() {
        guard !visiting else { return }
        projectionScope = nil
        editorLookup = UUID()
        workflow.clearProvider()
        clearHistory()
        shownRevision = nil
    }

    var historyUnavailable: Bool {
        !localOnly && current() != nil && historyContextRevision == revisions?.context && workflow.historyUnavailable
    }

    private func clearHistory() {
        invalidateNativeSearch()
        clearSuggestions()
        pendingHistory = nil
        shownFrequent = []
        historyContextRevision = nil
        _ = workflow.beginHistory(for: lookup)
    }

    func beginHistory() -> (token: UUID, profile: UUID, query: String)? {
        let query = workflow.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !localOnly, !isPrivate, !visiting, let revisions, current() != nil, workflow.provider == nil,
            workspace?.profileIsAccessible(profileID) == true,
            query.utf16.count <= 2048,
            let request = workflow.beginHistory(for: lookup)
        else { return nil }
        let token = UUID()
        pendingHistory = (token, request)
        historyContextRevision = revisions.context
        shownRevision = nil
        return (token, profileID, query)
    }

    func finishHistory(
        token: UUID, profile: UUID, count: Int, counted: Bool, read: (Int) -> HistoryMatch?
    ) -> Bool {
        guard !isPrivate, !visiting, let revisions, current() != nil, profile == profileID,
            workspace?.profileIsAccessible(profileID) == true,
            historyContextRevision == revisions.context,
            let pendingHistory, token == pendingHistory.token,
            (-1...(counted ? Self.countedHistoryLimit : Self.historyLimit)).contains(count)
        else { return false }
        self.pendingHistory = nil
        var matches = count < 0 ? nil : (0..<count).compactMap(read)
        if counted, let rows = matches { matches = HistoryMatch.ranked(rows) }
        workflow.finishHistory(
            matches, request: pendingHistory.request, current: lookup)
        shownRevision = nil
        return true
    }

    private func clearSuggestions() {
        pendingSuggestions = nil
        suggestions = nil
        workflow.clearSuggestions()
    }

    func beginSuggestions() -> (token: UUID, profile: UUID, query: String)? {
        guard !visiting else { return nil }
        guard !localOnly, folioLookup != lookup || !hasFolioMatches,
            nativeSearchEnabled, nativeSuggestionsEnabled, !isPrivate, let context = current(),
            let revisions, nativeContextRevision == revisions.context,
            let nativeSearch, nativeSearch.state == 1, nativeSearch.revision == revisions.rows,
            nativeSearch.query == workflow.query,
            lookup.canRequestSuggestions(isPrivate: isPrivate),
            case .search = desktopNavigation(workflow.query, searchEngine: context.preferences.searchEngine)
        else { return nil }
        let hadSuggestions = suggestions != nil
        clearSuggestions()
        let token = UUID()
        pendingSuggestions = (token, lookup, revisions.rows)
        if hadSuggestions { shownRevision = nil }
        return (token, profileID, workflow.query)
    }

    func finishSuggestions(token: UUID, profile: UUID, endpoint: URL?, data: Data?) -> Bool {
        guard !isPrivate, !visiting, nativeSuggestionsEnabled, current() != nil,
            let revisions, profile == profileID, let pending = pendingSuggestions,
            pending.token == token, pending.lookup == lookup, pending.revision == revisions.rows
        else { return false }
        invalidateNativeSearch()
        pendingSuggestions = nil
        if let endpoint, let data {
            let request = CommandBarSession.SuggestionRequest(lookup: pending.lookup, url: endpoint)
            workflow.finishSuggestions(SearchSuggestions.parse(data), request: request, current: request)
            suggestions = (request, revisions.rows)
        } else {
            suggestions = nil
            workflow.clearSuggestions()
        }
        shownRevision = nil
        return true
    }

    private func invalidateNativeSearch() {
        nativeSearch = nil
        if nativeSearchEnabled { shownRevision = nil }
    }

    private func searchURL(_ text: String, fallback: URL) -> URL? {
        guard nativeSearchEnabled else { return fallback }
        guard let nativeSearch, nativeSearch.state == 1,
            nativeSearch.query == workflow.query, nativeSearch.revision == revisions?.rows
        else { return nil }
        return nativeSearch.urls[text]
    }

    func setNativeSearch(
        profile: UUID, query: String, state: Int32, suggestions allowed: Bool, epoch: UInt64, urls: [String: URL]
    ) -> Bool {
        guard !visiting, profile == profileID, query == workflow.query,
            let context = current(), let revisions, (0...2).contains(state),
            nativeEpoch.map({ epoch >= $0 }) ?? true
        else { return false }
        var expected = Set<String>()
        if workflow.provider == nil {
            if case .search = desktopNavigation(query, searchEngine: context.preferences.searchEngine) {
                expected.insert(query)
            }
            if allowed, nativeEpoch == epoch {
                for case .suggestion(let text) in results(
                    workspace: context.workspace, space: context.space, preferences: context.preferences,
                    includeFrequent: false)
                {
                    expected.insert(text)
                }
            }
        }
        guard state == 1 ? Set(urls.keys) == expected : urls.isEmpty else { return false }
        let next = NativeSearch(
            query: query, revision: revisions.rows, state: state, suggestions: allowed, epoch: epoch, urls: urls)
        if nativeSearchEnabled, nativeSearch == next { return true }
        if state != 1 || nativeSuggestionsEnabled != allowed || nativeEpoch != epoch { clearSuggestions() }
        nativeSearchEnabled = true
        nativeSuggestionsEnabled = allowed
        nativeEpoch = epoch
        nativeContextRevision = revisions.context
        nativeSearch = next
        shownRevision = nil
        return true
    }

    func enableNewDocument() -> Bool {
        guard !visiting, !addingSplit, current() != nil else { return false }
        if newDocumentEnabled { return true }
        newDocumentEnabled = true
        shownRevision = nil
        return true
    }

    private func offersNewDocument(
        in context: (workspace: Workspace, space: AvenSpace, preferences: ProfilePreferences)
    ) -> Bool {
        let query = workflow.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard newDocumentEnabled, !addingSplit, !localOnly, workflow.provider == nil,
            query.isEmpty || BrowserCommand.newDocument.title.localizedStandardContains(query)
        else { return false }
        if isPrivate {
            guard let privateWindow else { return false }
            return privateWindow.newDocumentURL(
                generation: privateWindow.generation,
                selected: context.space.selectedTabID) != nil
        }
        guard workspace?.profileIsAccessible(context.space.profileID) == true,
            case .openProfileURL(let url, let profile) = context.workspace.commandIntent(
                .newDocument,
                context: BrowserCommandContext(selectedTab: context.space.selectedTabID), isPrivate: false)
        else { return false }
        return profile == context.space.profileID && isDesktopPage(url)
    }

    func moveSelection(_ offset: Int) {
        guard !visiting, let revisions, shownRevision == revisions.rows else { return }
        let count = shownResults.count + (shownNewDocument ? 1 : 0)
        // Deleting an offered suffix can restore the exact lookup draft.
        // Reset explicit selection without restarting its pending requests.
        if offset == Int(Int32.min) {
            workflow.resetSelection()
            return
        }
        let distance = max(-count, min(offset, count))
        workflow.moveSelection(by: distance, rowCount: count)
        if distance != 0 { workflow.previewSelection(in: shownResults) }
    }

    func completion(_ preview: UnsafeMutablePointer<Int32>) -> String? {
        guard !visiting, let revisions, shownRevision == revisions.rows, current() != nil,
            shownLookup == lookup,
            case .fill(let text) = workflow.completion(in: shownResults, tab: false, input: nil),
            !text.isEmpty, !text.utf8.contains(0)
        else { return nil }
        preview.pointee = workflow.previewText(in: shownResults) == nil ? 0 : 1
        return text
    }

    private func current() -> (workspace: Workspace, space: AvenSpace, preferences: ProfilePreferences)? {
        let starting = isPrivate ? privateWindow?.snapshot : workspace?.commandSnapshot(in: child)
        guard let snapshot = starting, snapshot.selectedSpaceID == spaceID,
            splitContextRevision.map({ $0 == revisions?.context }) ?? true,
            let index = snapshot.spaceIndex(spaceID)
        else { return nil }
        let space = snapshot.spaces[index]
        if scopedSplitPolicy {
            guard let workspace, let splitAnchor,
                (try? workspace.validateSplitCommand(
                    in: child, space: spaceID, selected: splitAnchor, split: initialSplit)) != nil
            else { return nil }
        }
        if let editTabID, editTabID != space.selectedTabID || snapshot.profile(forTab: editTabID) != profileID {
            return nil
        }
        guard editTabID != nil || space.profileID == profileID else { return nil }
        let preferences = snapshot.profiles.first { $0.id == profileID }?.preferences ?? ProfilePreferences()
        return (snapshot, space, preferences)
    }

    private func results(
        workspace: Workspace, space: AvenSpace, preferences: ProfilePreferences, includeFrequent: Bool
    ) -> [CommandBarResult] {
        let visible = addingSplit ? space.visibleTabIDs : []
        var excluded = space.tabs.filter { $0.folioID == nil && visible.contains($0.id) }.map(\.url)
        if includeFrequent, !isPrivate, !commandsOnly, workflow.query.isEmpty,
            self.workspace?.profileIsAccessible(profileID) == true
        {
            shownFrequent = workflow.mostVisited(for: lookup, excluding: excluded)
            excluded += shownFrequent.map(\.url)
        }
        let input = desktopNavigation(workflow.query, searchEngine: preferences.searchEngine)
        let excludedTabs = space.tabs.compactMap { tab -> UUID? in
            if tab.folioID != nil { return tab.id }
            guard addingSplit else { return nil }
            return space.split(containing: tab.id) != nil || !workspace.permitsDesktopSplitPane(tab, in: space)
                ? tab.id : nil
        }
        return workflow.results(
            tabs: CommandBarResult.openTabs(
                matching: workflow.query, in: space, excluding: space.selectedTabID, splitTabIDs: excludedTabs),
            providers: CommandBarResult.providers(matching: workflow.query, from: preferences.searchProviders),
            closed: CommandBarResult.closedTabCandidates(
                matching: workflow.query, in: workspace.archivedTabs ?? [], profileID: profileID),
            excluding: excluded,
            suggestions: (nativeSearchEnabled ? nativeSuggestionsEnabled : preferences.suggestions)
                && suggestions?.revision == revisions?.rows
                ? suggestions?.request : nil,
            history: isPrivate || (includeFrequent && workflow.query.isEmpty) ? nil : lookup,
            ordering: .adaptive(input))
    }

    // Editing an Essential keeps its search context, but the navigation itself
    // uses an ordinary tab in the Space's profile. A split has its own routing.
    private func newTabProfile(in workspace: Workspace, asSplit: Bool) -> UUID? {
        guard !asSplit, !addingSplit, let editTabID, let index = workspace.spaceIndex(spaceID),
            let tab = workspace.spaces[index].tabs.first(where: { $0.id == editTabID }),
            CommandBarSession.navigationTab(editingCurrent: true, selectedTab: tab) == nil
        else { return nil }
        return workspace.spaces[index].profileID
    }

    private func canOpen(_ url: URL, workspace: Workspace, asSplit: Bool = false) -> Bool {
        if scopedSplitPolicy {
            return isDesktopPage(url)
                && (workspace.websiteProfile(for: url, isPrivate: false)
                    .map { id in workspace.profiles.contains { $0.id == id } } ?? true)
        }
        let origin = newTabProfile(in: workspace, asSplit: asSplit) ?? profileID
        return isDesktopPage(url)
            && (!(addingSplit || child != nil)
                || workspace.redirectProfile(for: url, originatingProfile: origin, isPrivate: false) == nil)
    }

    private func navigationRow(
        preferences: ProfilePreferences, workspace: Workspace, asSplit: Bool = false
    ) -> CommandRow {
        let query = workflow.query
        if let provider = workflow.provider {
            return CommandRow(
                kind: .navigation, title: query, action: "Search \(provider.name)",
                enabled: provider.url(for: query).map { canOpen($0, workspace: workspace, asSplit: asSplit) } ?? false)
        }
        switch desktopNavigation(query, searchEngine: preferences.searchEngine) {
        case .page(let url):
            return CommandRow(
                kind: .navigation, title: query, action: "Open URL",
                enabled: canOpen(url, workspace: workspace, asSplit: asSplit))
        case .search(let url):
            return CommandRow(
                kind: .navigation, id: nativeSearchEnabled ? Self.nativeSearchRowID : "", title: query,
                action: "Search the Web",
                enabled: searchURL(query, fallback: url).map { canOpen($0, workspace: workspace, asSplit: asSplit) }
                    ?? false)
        case .application, nil:
            return CommandRow(kind: .navigation, title: query, action: "Cannot Open Address", enabled: false)
        }
    }

    struct EditorStatus: Encodable, Equatable {
        enum Empty: String, Encodable { case start, query, commands, provider }
        let historyUnavailable: Bool
        let empty: Empty?
        let provider: String?
        var split: DesktopWorkspace.SplitAvailability?
    }

    func editorStatus(rows: DesktopCommandRows, guidance: DesktopCommandTransfer.SplitGuidance?) -> EditorStatus? {
        let base = editorStatus
        guard let guidance, acceptsEditorInput, !commandsOnly, let workspace,
            let row = rows.list.first(where: { $0.selected }), row.enabled
        else { return base }
        // Preview runs the existing submission rules on a workflow copy. Switching
        // an existing tab needs additional destination checks outside this slice.
        let (kind, _) = resolveSubmission(index: nil, providerOnly: false, asSplit: true, preview: true)
        guard kind == .navigate else { return base }
        guard
            let availability = try? workspace.splitCommandAvailability(
                in: child, space: spaceID, selected: splitAnchor, split: initialSplit)
        else { return base }
        switch (guidance, availability) {
        case (.available, .ready), (.refused, .full), (.refused, .noPage):
            var result = base ?? EditorStatus(historyUnavailable: false, empty: nil, provider: nil)
            result.split = availability
            return result
        default: return base
        }
    }

    /// Sample only after a validated projection. Enumeration has already retired
    /// missing providers and cleared history from an obsolete context.
    var editorStatus: EditorStatus? {
        guard let shownLookup else { return nil }
        let unavailable = !localOnly && workflow.historyUnavailable(for: shownLookup)
        if listCount > 0 {
            return unavailable ? EditorStatus(historyUnavailable: true, empty: nil, provider: nil) : nil
        }
        if let provider = workflow.provider {
            // Preserve the saved provider and its identity. Only the hint is single-line.
            var name = ""
            for scalar in provider.name.unicodeScalars {
                let separator = scalar.properties.generalCategory == .control || CharacterSet.newlines.contains(scalar)
                name.unicodeScalars.append(separator ? " " : scalar)
            }
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return EditorStatus(
                historyUnavailable: false, empty: name.isEmpty ? .start : .provider,
                provider: name.isEmpty ? nil : name)
        }
        let empty: EditorStatus.Empty
        if commandsOnly {
            empty = .commands
        } else {
            empty = !addingSplit && !unavailable && !workflow.query.isEmpty ? .query : .start
        }
        return EditorStatus(historyUnavailable: unavailable, empty: empty, provider: nil)
    }

    /// A navigation row can keep the same visible text while the native search URL changes.
    struct ProjectionStamp: Equatable {
        fileprivate let rows: UInt64
        fileprivate let workspace: UInt64?
        fileprivate let access: UInt64?
        fileprivate let search: NativeSearch?
    }

    var projectionStamp: ProjectionStamp? {
        guard !visiting, let revisions, revisions.context == initialContextRevision,
            shownRevision == revisions.rows, shownLookup == lookup
        else { return nil }
        return ProjectionStamp(
            rows: revisions.rows, workspace: workspace?.revision, access: workspace?.protectedAccessRevision,
            search: nativeSearch)
    }

    func belongs(to owner: DesktopWorkspace, window: UUID, space: UUID) -> Bool {
        !isPrivate && workspace === owner && (child ?? owner.primaryWindowID) == window && spaceID == space
    }

    func projectedRows(includeFrequent: Bool = false) -> DesktopCommandRows? {
        guard !visiting, let revisions, revisions.context == initialContextRevision else { return nil }
        if isPrivate {
            guard workspace == nil, child == nil else { return nil }
        } else {
            guard let workspace, !workspace.visiting,
                child == nil || revisions.window?.owner === workspace,
                workspace.spaceIsAccessible(spaceID), workspace.profileIsAccessible(profileID)
            else { return nil }
        }
        var rows: [(CommandRow, Bool)] = []
        enumerateRows(includeFrequent: includeFrequent) { row, selected in rows.append((row, selected)) }
        guard shownRevision == revisions.rows, let shownLookup, shownLookup == lookup else { return nil }
        let scope = projectionScope.flatMap { $0.lookup == shownLookup ? $0.id : nil } ?? UUID()
        projectionScope = (shownLookup, scope)
        var list: [DesktopCommandRows.Row] = []
        var frequent: [DesktopCommandRows.Row] = []
        for (index, (row, selected)) in rows.enumerated() {
            let target: DesktopCommandRows.Target
            if shownResults.indices.contains(index) {
                target = projectionTarget(shownResults[index])
            } else if shownNewDocument && index == shownResults.count {
                target = .newDocument
            } else if let match = self.frequent(at: index) {
                target = .frequent(match.id)
            } else {
                return nil
            }
            let item = DesktopCommandRows.Row(
                id: .init(scope: scope, target: target), title: row.title, detail: row.detail,
                hint: row.action, enabled: row.enabled, selected: selected)
            if index < listCount { list.append(item) } else { frequent.append(item) }
        }
        return DesktopCommandRows(list: list, frequent: frequent)
    }

    private func projectionTarget(_ item: CommandCatalogRow) -> DesktopCommandRows.Target {
        switch item {
        case .folio(let id, _): return .folio(id, generation: folioGenerations[id])
        case .action(let action): return .action(action.target)
        case .browse: return .browse
        case .destination(let result):
            switch result {
            case .provider(let provider): return .provider(provider.id)
            case .navigation: return .navigation
            case .tab(let tab): return .openTab(tab.id)
            case .closed(let tab): return .closedTab(tab.id)
            case .history(let match): return .history(match.id)
            case .suggestion(let text): return .suggestion(text)
            }
        }
    }

    func visit(_ visitor: CommandBarVisitor, context: UnsafeMutableRawPointer?, includeFrequent: Bool = false) {
        enumerateRows(includeFrequent: includeFrequent) { row, selected in
            row.visit(visitor, context: context, selected: selected)
        }
    }

    private func enumerateRows(includeFrequent: Bool, emit: (CommandRow, Bool) -> Void) {
        guard !visiting else { return }
        let previousLookup = shownLookup
        let previous = shownResults
        let selectedDocument = shownNewDocument && workflow.selectedIndex == shownResults.count
        shownRevision = nil
        shownLookup = nil
        shownResults = []
        shownFrequent = []
        shownNewDocument = false
        guard let revisions, let contextValues = current() else { return }
        if workflow.retireMissingProvider(in: contextValues.preferences.searchProviders) {
            editorLookup = UUID()
            clearHistory()
        }
        if let historyContextRevision, historyContextRevision != revisions.context { clearHistory() }
        var actions: [CommandAction] = []
        if actionsAllowed, var available = catalog {
            if profileID != contextValues.space.profileID || workspace?.profileIsAccessible(profileID) != true {
                available.remove(.chromium)
            }
            actions = available.actions(
                in: contextValues.workspace, space: contextValues.space, isPrivate: isPrivate,
                privateOverrides: privateWindow?.windowsShortcutOverrides)
        }
        if !searchingFolios {
            shownResults = CommandCatalogRow.rows(
                query: workflow.query, enabled: actionsAllowed, actions: actions,
                destinations: results(
                    workspace: contextValues.workspace, space: contextValues.space,
                    preferences: contextValues.preferences, includeFrequent: includeFrequent))
        }
        if folioLookup == lookup, revisions.context == initialContextRevision, !commandsOnly,
            workspace?.spaceIsAccessible(spaceID) == true, workspace?.profileIsAccessible(profileID) == true
        {
            shownResults = CommandCatalogRow.insertingFolios(
                folioTitles, in: shownResults, first: searchingFolios || (addingSplit && !workflow.query.isEmpty))
        }
        shownRevision = revisions.rows
        shownNewDocument = offersNewDocument(in: contextValues)
        shownLookup = lookup
        if previousLookup == shownLookup {
            if workflow.hasPreview {
                workflow.reconcileSelection(in: shownResults)
            } else if selectedDocument && shownNewDocument {
                workflow.selectedIndex = shownResults.count
            } else {
                workflow.retainSelection(from: previous, in: shownResults)
            }
        }
        workflow.clampSelection(rowCount: shownResults.count + (shownNewDocument ? 1 : 0))
        visiting = true
        defer { visiting = false }
        for (index, item) in shownResults.enumerated() {
            let row: CommandRow
            switch item {
            case .folio(let id, let name):
                // The native action rechecks both tokens after the command overlay closes.
                let generation = folioGenerations[id]
                row = CommandRow(
                    kind: .folio, id: id.uuidString + "." + (generation?.uuidString ?? ""), title: name,
                    action: addingSplit ? "Folio · Add to Split" : "Folio", enabled: generation != nil)
            case .action(let action):
                let id = DesktopCommandCatalog.identifier(action.target)
                row = CommandRow(
                    kind: .action, id: id ?? "", title: action.title, detail: action.unavailable ?? "",
                    action: action.shortcut ?? action.category, enabled: id != nil && action.unavailable == nil)
            case .browse(let query):
                row = CommandRow(
                    kind: .browse, id: "browse",
                    title: query.isEmpty ? "Browse Commands" : "Show All Matching Commands",
                    action: ">")
            case .destination(let destination):
                row = destinationRow(
                    destination, preferences: contextValues.preferences, workspace: contextValues.workspace)
            }
            emit(row, index == workflow.selectedIndex)
        }
        if shownNewDocument {
            let row = CommandRow(
                kind: .navigation, id: BrowserCommand.newDocument.rawValue,
                title: BrowserCommand.newDocument.title, action: "New Document"
            )
            emit(row, workflow.selectedIndex == shownResults.count)
        }
        for (index, match) in shownFrequent.enumerated() {
            let row = CommandRow(
                kind: .frequent, id: String(index + 1), title: match.displayTitle,
                detail: CommandBarResult.displayAddress(match.url), action: "Frequent site",
                enabled: canOpen(match.url, workspace: contextValues.workspace)
            )
            emit(row, false)
        }
    }

    private func destinationRow(
        _ item: CommandBarResult, preferences: ProfilePreferences, workspace: Workspace
    ) -> CommandRow {
        switch item {
        case .provider(let provider):
            return CommandRow(
                kind: .provider, id: provider.id.uuidString, title: provider.name,
                action: "Press Tab to search")
        case .navigation:
            return navigationRow(preferences: preferences, workspace: workspace)
        case .tab(let tab):
            return CommandRow(
                kind: .openTab, id: tab.id.uuidString, title: tab.displayTitle,
                detail: CommandBarResult.displayAddress(tab.url),
                action: addingSplit ? "Add to Split" : "Switch to Tab",
                enabled: isDesktopPage(tab.url))
        case .closed(let tab):
            return CommandRow(
                kind: .closedTab, id: tab.id.uuidString, title: tab.displayTitle,
                detail: CommandBarResult.displayAddress(tab.url), action: "Closed Tab",
                enabled: canOpen(tab.url, workspace: workspace))
        case .history(let match):
            return CommandRow(
                kind: .history, title: match.displayTitle, detail: CommandBarResult.displayAddress(match.url),
                action: "History", enabled: canOpen(match.url, workspace: workspace))
        case .suggestion(let text):
            return CommandRow(
                kind: .suggestion, title: text, action: "Search the Web",
                enabled: searchURL(text, fallback: preferences.searchEngine.url(text))
                    .map { canOpen($0, workspace: workspace) } ?? false)
        }
    }

    func visitDecoration(
        index: Int, context: UnsafeMutableRawPointer?, visitor: CommandBarDecorationVisitor
    ) -> Bool {
        guard !visiting, let revisions, shownRevision == revisions.rows, let values = current(),
            index >= -1, index < listCount + shownFrequent.count
        else { return false }
        let item: CommandBarResult
        if index == -1 {
            guard let provider = workflow.provider else { return false }
            item = .provider(provider)
        } else if let match = frequent(at: index) {
            item = .history(match)
        } else {
            guard shownResults.indices.contains(index),
                case .destination(let destination) = shownResults[index]
            else { return false }
            item = destination
        }
        var id = ""
        var source: AvenTab?
        var url: URL?
        var custom = ""
        switch item {
        case .tab(let tab), .closed(let tab):
            id = tab.id.uuidString
            source = tab
            url = tab.url
            custom = tab.icon ?? ""
        case .history(let match):
            url = match.url
        case .provider(let provider):
            id = provider.id.uuidString
            url = provider.faviconURL
            if index == -1, let host = url?.host {
                source = values.space.tabs.first {
                    $0.url.host == host && ($0.profileID ?? values.space.profileID) == profileID
                }
            }
        case .navigation:
            if workflow.provider == nil,
                case .page(let address) = desktopNavigation(
                    workflow.query, searchEngine: values.preferences.searchEngine)
            {
                url = address
            }
        case .suggestion: break
        }
        if index >= 0, source == nil, let url {
            source = values.workspace.faviconTab(for: url, profile: profileID)
        }
        let bytes = isPrivate ? nil : source?.faviconData.flatMap { $0.count <= 1_048_576 ? $0 : nil }
        let tabID = source?.id.uuidString ?? ""
        let address = url?.absoluteString ?? ""
        visiting = true
        defer { visiting = false }
        profileID.uuidString.withCString { profile in
            id.withCString { id in
                tabID.withCString { tab in
                    address.withCString { address in
                        custom.withCString { custom in
                            if let bytes {
                                bytes.withUnsafeBytes { buffer in
                                    visitor(
                                        context, profile, id, tab, address, custom,
                                        buffer.bindMemory(to: UInt8.self).baseAddress, Int32(buffer.count))
                                }
                            } else {
                                visitor(context, profile, id, tab, address, custom, nil, 0)
                            }
                        }
                    }
                }
            }
        }
        return self.revisions?.rows == revisions.rows && self.revisions?.context == revisions.context
            && current() != nil
    }

    func supportsSubmission(of target: DesktopCommandRows.Target) -> Bool {
        if case .folio = target { return false }
        return !addingSplit && !isPrivate
    }

    private func tabProvider(for selected: CommandCatalogRow, preferences: ProfilePreferences) -> SearchProvider? {
        let input = desktopNavigation(workflow.query, searchEngine: preferences.searchEngine)
        return CommandCatalogRow.providerForTab(selected, rows: shownResults, input: input)
    }

    /// Resolve the same implicit list selection as submit(index: nil). Tab can target a different provider row.
    func keyboardTarget(in rows: DesktopCommandRows, draft: String, providerOnly: Bool) -> DesktopCommandRows.Target? {
        let index = workflow.selectedIndex
        guard !isPrivate, !addingSplit, workflow.query.utf8.elementsEqual(draft.utf8),
            rows.list.indices.contains(index), rows.list[index].selected
        else { return nil }
        let selected = rows.list[index]
        if providerOnly {
            guard shownResults.indices.contains(index), let context = current(),
                let provider = tabProvider(for: shownResults[index], preferences: context.preferences),
                rows.list.contains(where: { $0.enabled && $0.id.target == .provider(provider.id) })
            else { return nil }
            return .provider(provider.id)
        }
        guard selected.enabled, supportsSubmission(of: selected.id.target) else { return nil }
        return selected.id.target
    }

    func submitKeyboard(_ key: DesktopCommandTransfer.VerifiedKey) -> (DesktopCommandSubmission, String)? {
        let (kind, value) = submit(index: nil, providerOnly: key.providerOnly)
        guard kind != .none, let value else { return nil }
        return (kind, value)
    }

    func submitRow(_ row: DesktopCommandTransfer.VerifiedRow) -> (DesktopCommandSubmission, String)? {
        guard supportsSubmission(of: row.target) else { return nil }
        let (kind, value) = submit(index: row.index, providerOnly: false)
        guard kind != .none, let value else { return nil }
        return (kind, value)
    }

    fileprivate func submit(index: Int?, providerOnly: Bool) -> (DesktopCommandSubmission, String?) {
        guard !addingSplit else { return (.none, nil) }
        return resolveSubmission(index: index, providerOnly: providerOnly)
    }

    // Modifier submission keeps the displayed query, provider and row identity.
    // A normal command bar must still refer to its original window and panes.
    private var canSubmitSplit: Bool {
        if addingSplit { return true }
        guard let workspace, let splitAnchor, revisions?.context == initialContextRevision else { return false }
        return
            (try? workspace.validateSplitCommand(
                in: child, space: spaceID, selected: splitAnchor, split: initialSplit)) != nil
    }

    fileprivate func submitSplit(index: Int?, providerOnly: Bool) -> (SplitSubmission, String?) {
        guard canSubmitSplit, let workspace else { return (.none, nil) }
        let (kind, value) = resolveSubmission(index: index, providerOnly: providerOnly, asSplit: true)
        guard let value else { return (.none, nil) }
        if kind == .provider { return (.provider, value) }
        do {
            if scopedSplitPolicy || !addingSplit {
                guard let splitAnchor else { return (.none, nil) }
                let tab = kind == .selectTab ? UUID(uuidString: value) : nil
                let url = kind == .navigate ? URL(string: value) : nil
                let selected = try workspace.submitScopedSplitCommand(
                    in: child, space: spaceID, selected: splitAnchor, split: initialSplit, tab: tab, url: url)
                return (.committed, selected.uuidString)
            }
            let selected = try workspace.mutate { snapshot in
                guard let index = snapshot.spaceIndex(spaceID), let anchor = snapshot.spaces[index].selectedTabID
                else { throw WorkspaceStatus.invalid }
                if kind == .selectTab, let tab = UUID(uuidString: value) {
                    try snapshot.addDesktopSplitPane(tab, beside: anchor, layout: "", in: index)
                    return tab
                }
                guard kind == .navigate, let url = URL(string: value) else { throw WorkspaceStatus.invalid }
                return try snapshot.appendDesktopSplitPage(url, beside: anchor, in: index)
            }
            return (.committed, selected.uuidString)
        } catch {
            return (.none, nil)
        }
    }

    func visitSplitSubmission(
        index: Int?, providerOnly: Bool, context: UnsafeMutableRawPointer?, visitor: DesktopSplitSubmissionVisitor
    ) -> Bool {
        guard !visiting, (scopedSplitPolicy || !addingSplit), canSubmitSplit, let revisions,
            shownRevision == revisions.rows,
            let current = current()
        else { return false }
        let (kind, value) = resolveSubmission(
            index: index, providerOnly: providerOnly, asSplit: true, preview: true)
        guard let value, kind != .none else { return false }
        let url: String
        let profile: String
        if kind == .provider {
            url = ""
            profile = ""
        } else if kind == .selectTab,
            let id = UUID(uuidString: value), let tab = current.space.tabs.first(where: { $0.id == id })
        {
            url = tab.url.absoluteString
            profile = (tab.profileID ?? current.space.profileID).uuidString
        } else if kind == .navigate, let destination = URL(string: value), isDesktopPage(destination) {
            url = destination.absoluteString
            profile =
                (current.workspace.websiteProfile(for: destination, isPrivate: false)
                ?? current.space.profileID).uuidString
        } else {
            return false
        }
        guard profile.isEmpty || current.workspace.profiles.contains(where: { $0.id.uuidString == profile })
        else { return false }
        visiting = true
        defer { visiting = false }
        value.withCString { value in
            url.withCString { url in
                profile.withCString { profile in
                    workflow.query.withCString { query in
                        (workflow.provider?.id.uuidString ?? "").withCString { provider in
                            visitor(
                                context, kind.rawValue, value, url, profile, revisions.rows,
                                revisions.context, query, provider)
                        }
                    }
                }
            }
        }
        return true
    }

    private func resolveSubmission(
        index: Int?, providerOnly: Bool, asSplit: Bool = false, preview: Bool = false
    ) -> (DesktopCommandSubmission, String?) {
        guard !visiting, let revisions, shownRevision == revisions.rows, let context = current()
        else { return (.none, nil) }
        let explicit = index != nil
        let index = index ?? workflow.selectedIndex
        if index == shownResults.count, shownNewDocument {
            guard !providerOnly, !asSplit, !preview, offersNewDocument(in: context) else { return (.none, nil) }
            if isPrivate {
                guard let privateWindow,
                    let url = privateWindow.newDocumentURL(
                        generation: privateWindow.generation,
                        selected: context.space.selectedTabID)
                else { return (.none, nil) }
                return (.newDocument, url.absoluteString)
            }
            return (.newDocument, BrowserCommand.newDocument.rawValue)
        }
        let selected: CommandCatalogRow
        if let match = frequent(at: index) {
            guard explicit, !providerOnly, !isPrivate, workflow.query.isEmpty, workflow.provider == nil,
                workspace?.profileIsAccessible(profileID) == true
            else { return (.none, nil) }
            selected = .destination(.history(match))
        } else {
            guard shownResults.indices.contains(index) else { return (.none, nil) }
            selected = shownResults[index]
        }
        let item: CommandBarResult
        if providerOnly {
            guard let provider = tabProvider(for: selected, preferences: context.preferences) else {
                return (.none, nil)
            }
            item = .provider(provider)
        } else {
            switch selected {
            case .folio: return (.none, nil)
            case .destination(let destination): item = destination
            case .browse(let query):
                guard actionsAllowed, !asSplit, !preview else { return (.none, nil) }
                return (.browse, ">" + query)
            case .action(let action):
                guard actionsAllowed, !asSplit, !preview, action.unavailable == nil,
                    revisions.context == initialContextRevision,
                    let id = DesktopCommandCatalog.identifier(action.target)
                else { return (.none, nil) }
                if action.target == .siteSettings {
                    guard let tab = context.space.tabs.first(where: { $0.id == context.space.selectedTabID }),
                        let address = PageActionPresentation.siteSettingsURL(for: tab.url)
                    else { return (.none, nil) }
                    return (.action, address.absoluteString)
                }
                return (.action, id)
            }
        }
        let navigation: DesktopCommandSubmission =
            newTabProfile(in: context.workspace, asSplit: asSplit) == nil ? .navigate : .navigateNewTab
        let canNavigate = navigationRow(
            preferences: context.preferences, workspace: context.workspace, asSplit: asSplit
        ).enabled
        var resolved = workflow
        let submission = resolved.submit(item, canNavigate: canNavigate, addingSplit: asSplit)
        if !preview {
            editorLookup = UUID()
            workflow = resolved
        }
        switch submission {
        case .none:
            if case .provider(let provider) = item {
                if !preview {
                    clearHistory()
                    shownRevision = nil
                }
                return (.provider, provider.name)
            }
            return (.none, nil)
        case .navigate(let text, _):
            switch desktopNavigation(text, searchEngine: context.preferences.searchEngine) {
            case .page(let url):
                guard child == nil || canOpen(url, workspace: context.workspace, asSplit: asSplit)
                else { return (.none, nil) }
                return (navigation, url.absoluteString)
            case .search(let fallback):
                guard let url = searchURL(text, fallback: fallback),
                    child == nil || canOpen(url, workspace: context.workspace, asSplit: asSplit)
                else { return (.none, nil) }
                return (navigation, url.absoluteString)
            default: return (.none, nil)
            }
        case .search(let text, let provider, _):
            let url =
                provider.map { $0.url(for: text) }
                ?? searchURL(text, fallback: context.preferences.searchEngine.url(text))
            guard let url, isDesktopPage(url),
                child == nil || canOpen(url, workspace: context.workspace, asSplit: asSplit)
            else { return (.none, nil) }
            return (navigation, url.absoluteString)
        case .selectTab(let tab, _):
            guard let tab = context.space.tabs.first(where: { $0.id == tab }), isDesktopPage(tab.url)
            else { return (.none, nil) }
            return (.selectTab, tab.id.uuidString)
        }
    }
}

// Optional Windows command row. Existing clients and split bars keep their
// existing rows and submission values until explicitly opted in.
@c(aven_core_command_enable_new_document)
public func enableDesktopNewDocumentCommand(_ session: UnsafeMutableRawPointer?) -> Int32 {
    guard let session else { return 0 }
    return Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().enableNewDocument() ? 1 : 0
}

@c(aven_core_command_set_native_search)
public func setDesktopNativeSearch(
    _ session: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ query: UnsafePointer<CChar>?,
    _ texts: UnsafePointer<UnsafePointer<CChar>?>?, _ urls: UnsafePointer<UnsafePointer<CChar>?>?,
    _ count: Int32, _ state: Int32, _ effectiveSuggestions: Int32, _ epoch: UInt64
) -> Int32 {
    guard let session, let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        let query, let value = String(validatingCString: query), (0...6).contains(count), (0...2).contains(state),
        effectiveSuggestions == 0 || effectiveSuggestions == 1,
        state == 1 ? (count == 0 || (texts != nil && urls != nil)) : (count == 0 && texts == nil && urls == nil)
    else { return 0 }
    var destinations = [String: URL]()
    for index in 0..<Int(count) {
        guard let text = texts?[index].flatMap(String.init(validatingCString:)),
            destinations[text] == nil, let address = urls?[index].flatMap(String.init(validatingCString:)),
            let url = URL(string: address), isDesktopPage(url)
        else { return 0 }
        destinations[text] = url
    }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    return bar.setNativeSearch(
        profile: id, query: value, state: state, suggestions: effectiveSuggestions != 0, epoch: epoch,
        urls: destinations) ? 1 : 0
}

@c(aven_core_command_begin_suggestions)
public func beginDesktopSuggestions(
    _ session: UnsafeMutableRawPointer?, _ profile: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ query: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let profile, let query, profile != query else { return nil }
    profile.pointee = nil
    query.pointee = nil
    guard let session,
        let request = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().beginSuggestions()
    else { return nil }
    profile.pointee = copyString(request.profile.uuidString)
    query.pointee = copyString(request.query)
    return copyString(request.token.uuidString)
}

@c(aven_core_command_finish_suggestions)
public func finishDesktopSuggestions(
    _ session: UnsafeMutableRawPointer?, _ token: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ endpoint: UnsafePointer<CChar>?, _ response: UnsafePointer<UInt8>?, _ size: UInt, _ success: Int32
) -> Int32 {
    guard let session, let token, let id = String(validatingCString: token).flatMap(UUID.init(uuidString:)),
        let profile, let profileID = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        size <= 1_048_576, success == 0 || success == 1
    else { return 0 }
    var url: URL?
    var data: Data?
    if success == 1 {
        guard let endpoint, let address = String(validatingCString: endpoint), let value = URL(string: address),
            value.scheme?.lowercased() == "https", value.host?.isEmpty == false,
            value.user == nil, value.password == nil, size == 0 || response != nil
        else { return 0 }
        url = value
        data = response.map { Data(bytes: $0, count: Int(size)) } ?? Data()
    } else if endpoint != nil || response != nil || size != 0 {
        return 0
    }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    return bar.finishSuggestions(token: id, profile: profileID, endpoint: url, data: data) ? 1 : 0
}

@c(aven_core_command_begin_history)
public func beginCommandBarHistory(
    _ session: UnsafeMutableRawPointer?, _ profile: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ query: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    profile?.pointee = nil
    query?.pointee = nil
    guard let session, let profile, let query,
        let request = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().beginHistory()
    else { return nil }
    profile.pointee = copyString(request.profile.uuidString)
    query.pointee = copyString(request.query)
    return copyString(request.token.uuidString)
}

@c(aven_core_command_finish_history)
public func finishCommandBarHistory(
    _ session: UnsafeMutableRawPointer?, _ token: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ urls: UnsafePointer<UnsafePointer<CChar>?>?, _ titles: UnsafePointer<UnsafePointer<CChar>?>?,
    _ visited: UnsafePointer<Double>?, _ count: Int32
) -> Int32 {
    finishCommandHistory(session, token, profile, urls, titles, visited, nil, count, counted: false)
}

@c(aven_core_command_finish_counted_history)
public func finishCountedCommandBarHistory(
    _ session: UnsafeMutableRawPointer?, _ token: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ urls: UnsafePointer<UnsafePointer<CChar>?>?, _ titles: UnsafePointer<UnsafePointer<CChar>?>?,
    _ visited: UnsafePointer<Double>?, _ counts: UnsafePointer<Int32>?, _ count: Int32
) -> Int32 {
    finishCommandHistory(session, token, profile, urls, titles, visited, counts, count, counted: true)
}

private func finishCommandHistory(
    _ session: UnsafeMutableRawPointer?, _ token: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ urls: UnsafePointer<UnsafePointer<CChar>?>?, _ titles: UnsafePointer<UnsafePointer<CChar>?>?,
    _ visited: UnsafePointer<Double>?, _ counts: UnsafePointer<Int32>?, _ count: Int32, counted: Bool
) -> Int32 {
    guard let session, let token, let profile,
        let tokenID = String(validatingCString: token).flatMap(UUID.init(uuidString:)),
        let profileID = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        count <= 0 || (urls != nil && visited != nil && (!counted || counts != nil))
    else { return 0 }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    return bar.finishHistory(token: tokenID, profile: profileID, count: Int(count), counted: counted) { index in
        var title = titles?[index].flatMap(String.init(validatingCString:)) ?? ""
        // Chromium can use the full URL as a page's title.
        if let url = URL(string: title), let scheme = url.scheme,
            ["http", "https", "file"].contains(scheme.lowercased())
        {
            title = CommandBarResult.displayAddress(url)
        }
        guard let address = urls?[index].flatMap(String.init(validatingCString:)), let time = visited?[index],
            let match = HistoryMatch(snapshot: [
                "url": address, "title": title, "visited": time,
                "visits": Int(counts?[index] ?? 1),
            ]), isDesktopPage(match.url)
        else { return nil }
        return match
    } ? 1 : 0
}

@c(aven_core_command_history_unavailable)
public func commandBarHistoryUnavailable(_ session: UnsafeMutableRawPointer?) -> Int32 {
    guard let session else { return 0 }
    return Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().historyUnavailable ? 1 : 0
}

@c(aven_core_command_open)
public func openCommandBar(_ workspace: UnsafeMutableRawPointer?, _ editCurrent: Int32) -> UnsafeMutableRawPointer? {
    guard let workspace else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    guard let session = DesktopCommandBar(workspace: owner, editCurrent: editCurrent != 0) else { return nil }
    return Unmanaged.passRetained(session).toOpaque()
}

@c(aven_core_command_open_split)
public func openSplitCommandBar(_ workspace: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    guard let workspace else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    guard let session = DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: true) else { return nil }
    return Unmanaged.passRetained(session).toOpaque()
}

@c(aven_core_command_open_split_in_window)
public func openSplitCommandBarInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?
) -> UnsafeMutableRawPointer? {
    guard let workspace else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    var window: UUID?
    if let child {
        guard let requester = owner.regularWindow(for: child) else { return nil }
        window = requester.id
    }
    guard
        let session = DesktopCommandBar(
            workspace: owner, child: window, editCurrent: false, addingSplit: true, scopedSplitPolicy: true)
    else { return nil }
    return Unmanaged.passRetained(session).toOpaque()
}

@c(aven_core_regular_window_command_open)
public func openRegularWindowCommandBar(_ child: OpaquePointer?, _ editCurrent: Int32) -> UnsafeMutableRawPointer? {
    guard let child, editCurrent == 0 || editCurrent == 1 else { return nil }
    let window = DesktopRegularWindow.fromHandle(child)
    guard let owner = window.owner,
        let session = DesktopCommandBar(workspace: owner, child: window.id, editCurrent: editCurrent != 0)
    else { return nil }
    return Unmanaged.passRetained(session).toOpaque()
}

@c(aven_core_private_window_command_open)
public func openPrivateWindowCommandBar(_ handle: OpaquePointer?, _ editCurrent: Int32) -> UnsafeMutableRawPointer? {
    guard let handle, editCurrent == 0 || editCurrent == 1,
        let session = DesktopCommandBar(
            privateWindow: DesktopPrivateWindow.fromHandle(handle), editCurrent: editCurrent != 0)
    else { return nil }
    return Unmanaged.passRetained(session).toOpaque()
}

@c(aven_core_command_close)
public func closeCommandBar(_ session: UnsafeMutableRawPointer?) {
    if let session { Unmanaged<DesktopCommandBar>.fromOpaque(session).release() }
}

@c(aven_core_command_windows_catalog)
public func configureWindowsCommandCatalog(_ session: UnsafeMutableRawPointer?, _ capabilities: Int32) -> Int32 {
    guard let session else { return 0 }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    return bar.configureCatalog(DesktopCommandCatalog(rawValue: capabilities)) ? 1 : 0
}

#if AVEN_DESKTOP_FOLIO
    @MainActor
    @c(aven_core_command_enable_folios)
    public func enableDesktopCommandFolios(_ session: UnsafeMutableRawPointer?) -> Int32 {
        guard let session else { return 0 }
        return Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().refreshFolios() ? 1 : 0
    }
#endif

@c(aven_core_command_is_local)
public func commandBarIsLocal(_ session: UnsafeMutableRawPointer?) -> Int32 {
    guard let session else { return 0 }
    return Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().localOnly ? 1 : 0
}

@c(aven_core_command_set_query)
public func setCommandBarQuery(_ session: UnsafeMutableRawPointer?, _ query: UnsafePointer<CChar>?) {
    guard let session, let query, let text = String(validatingCString: query) else { return }
    Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().setQuery(text)
}

@c(aven_core_command_clear_provider)
public func clearCommandBarProvider(_ session: UnsafeMutableRawPointer?) {
    guard let session else { return }
    Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().clearProvider()
}

@c(aven_core_command_provider_name)
public func commandBarProviderName(_ session: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>? {
    guard let session else { return nil }
    let name = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().providerName
    return name.map(copyString)
}

@c(aven_core_command_completion)
public func commandBarCompletion(
    _ session: UnsafeMutableRawPointer?, _ preview: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    guard let preview else { return nil }
    preview.pointee = 0
    guard let session,
        let text = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().completion(preview)
    else { return nil }
    return copyString(text)
}

@c(aven_core_command_move_selection)
public func moveCommandBarSelection(_ session: UnsafeMutableRawPointer?, _ offset: Int32) {
    guard let session else { return }
    Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().moveSelection(Int(offset))
}

@c(aven_core_command_visit)
public func visitCommandBar(
    _ session: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: CommandBarVisitor?
) {
    guard let session, let visitor else { return }
    Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().visit(visitor, context: context)
}

@c(aven_core_command_visit_frequent)
public func visitCommandBarWithFrequent(
    _ session: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: CommandBarVisitor?
) {
    guard let session, let visitor else { return }
    Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().visit(
        visitor, context: context, includeFrequent: true)
}

@c(aven_core_command_visit_decoration1)
public func visitCommandBarDecoration(
    _ session: UnsafeMutableRawPointer?, _ index: Int64, _ context: UnsafeMutableRawPointer?,
    _ visitor: CommandBarDecorationVisitor?
) -> Int32 {
    guard let session, let visitor, let position = Int(exactly: index) else { return 0 }
    return Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue().visitDecoration(
        index: position, context: context, visitor: visitor) ? 1 : 0
}

@c(aven_core_command_submit)
public func submitCommandBar(
    _ session: UnsafeMutableRawPointer?, _ index: Int64, _ providerOnly: Int32, _ kind: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    guard let kind else { return nil }
    kind.pointee = DesktopCommandSubmission.none.rawValue
    guard let session, index >= -1, let position = Int(exactly: index) else { return nil }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    let (result, text) = bar.submit(index: position == -1 ? nil : position, providerOnly: providerOnly != 0)
    kind.pointee = result.rawValue
    return text.map(copyString)
}

@c(aven_core_command_submit_split)
public func submitSplitCommandBar(
    _ session: UnsafeMutableRawPointer?, _ index: Int64, _ providerOnly: Int32, _ kind: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    guard let kind else { return nil }
    kind.pointee = SplitSubmission.none.rawValue
    guard let session, index >= -1, let position = Int(exactly: index) else { return nil }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    let (result, text) = bar.submitSplit(index: position == -1 ? nil : position, providerOnly: providerOnly != 0)
    kind.pointee = result.rawValue
    return text.map(copyString)
}

public typealias DesktopSplitSubmissionVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UInt64, UInt64, UnsafePointer<CChar>, UnsafePointer<CChar>
    ) -> Void

@c(aven_core_command_prepare_split_submission)
public func prepareDesktopSplitSubmission(
    _ session: UnsafeMutableRawPointer?, _ index: Int64, _ providerOnly: Int32,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSplitSubmissionVisitor?
) -> Int32 {
    guard let session, let visitor, index >= -1, index <= Int64(Int.max), providerOnly == 0 || providerOnly == 1
    else { return 0 }
    let command = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    return command.visitSplitSubmission(
        index: index == -1 ? nil : Int(index), providerOnly: providerOnly != 0, context: context, visitor: visitor)
        ? 1 : 0
}
