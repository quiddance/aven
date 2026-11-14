import AvenCore
import Foundation

private enum ResultKind: Int32 {
    case provider, navigation, openTab, closedTab, history
}

private enum Submission: Int32 {
    case none, provider, navigate, selectTab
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

private final class DesktopCommandBar {
    private static let historyLimit = 20

    private weak var workspace: DesktopWorkspace?
    private weak var privateWindow: DesktopPrivateWindow?
    private let isPrivate: Bool
    private let child: UUID?
    private let spaceID: UUID
    private let profileID: UUID
    private let editTabID: UUID?
    private let splitContextRevision: UInt64?
    private var workflow = CommandBarSession()
    private var shownResults: [CommandBarResult] = []
    private var shownRevision: UInt64?
    private var visiting = false
    private var historyContextRevision: UInt64?
    private var pendingHistory: (token: UUID, request: CommandBarSession.HistoryRequest)?

    init?(
        workspace: DesktopWorkspace? = nil, child: UUID? = nil, privateWindow: DesktopPrivateWindow? = nil,
        editCurrent: Bool, addingSplit: Bool = false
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
        spaceID = space.id
        editTabID = editCurrent ? tab?.id : nil
        profileID = (editCurrent ? tab?.profileID : nil) ?? space.profileID
        splitContextRevision = addingSplit ? revisions.context : nil
        if editCurrent, let tab { workflow.query = tab.url.absoluteString }
    }

    var providerName: String? { revisions == nil ? nil : workflow.provider?.name }
    private var revisions: DesktopWorkspace.Revisions? {
        isPrivate ? privateWindow?.commandRevisions : workspace?.commandRevisions(in: child)
    }
    private var addingSplit: Bool { splitContextRevision != nil }

    private var lookup: CommandBarSession.Lookup {
        workflow.lookup(profileID: profileID, addingSplit: addingSplit)
    }

    func setQuery(_ query: String) {
        guard !visiting, query != workflow.query else { return }
        workflow.query = query
        workflow.queryChanged()
        pendingHistory = nil
        historyContextRevision = nil
        shownRevision = nil
    }

    func clearProvider() {
        guard !visiting else { return }
        workflow.clearProvider()
        clearHistory()
        shownRevision = nil
    }

    var historyUnavailable: Bool {
        current() != nil && historyContextRevision == revisions?.context && workflow.historyUnavailable
    }

    private func clearHistory() {
        pendingHistory = nil
        historyContextRevision = nil
        _ = workflow.beginHistory(for: lookup)
    }

    func beginHistory() -> (token: UUID, profile: UUID, query: String)? {
        let query = workflow.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !visiting, let revisions, current() != nil, workflow.provider == nil,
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
        token: UUID, profile: UUID, count: Int, read: (Int) -> HistoryMatch?
    ) -> Bool {
        guard !isPrivate, !visiting, let revisions, current() != nil, profile == profileID,
            historyContextRevision == revisions.context,
            let pendingHistory, token == pendingHistory.token, (-1...Self.historyLimit).contains(count)
        else { return false }
        self.pendingHistory = nil
        let matches = count < 0 ? nil : (0..<count).compactMap(read)
        workflow.finishHistory(
            matches, request: pendingHistory.request, current: lookup)
        shownRevision = nil
        return true
    }

    func moveSelection(_ offset: Int) {
        guard !visiting, let revisions, shownRevision == revisions.rows else { return }
        let distance = max(-shownResults.count, min(offset, shownResults.count))
        workflow.moveSelection(by: distance, rowCount: shownResults.count)
    }

    private func current() -> (workspace: Workspace, space: AvenSpace, preferences: ProfilePreferences)? {
        let starting = isPrivate ? privateWindow?.snapshot : workspace?.commandSnapshot(in: child)
        guard let snapshot = starting, snapshot.selectedSpaceID == spaceID,
            splitContextRevision.map({ $0 == revisions?.context }) ?? true,
            let index = snapshot.spaceIndex(spaceID)
        else { return nil }
        let space = snapshot.spaces[index]
        if let editTabID, editTabID != space.selectedTabID || snapshot.profile(forTab: editTabID) != profileID {
            return nil
        }
        guard editTabID != nil || space.profileID == profileID else { return nil }
        let preferences = snapshot.profiles.first { $0.id == profileID }?.preferences ?? ProfilePreferences()
        return (snapshot, space, preferences)
    }

    private func results(
        workspace: Workspace, space: AvenSpace, preferences: ProfilePreferences
    ) -> [CommandBarResult] {
        let visible = addingSplit ? space.visibleTabIDs : []
        var excluded = space.tabs.filter { visible.contains($0.id) }.map(\.url)
        if case .page(let url) = desktopNavigation(workflow.query, searchEngine: preferences.searchEngine) {
            excluded.append(url)
        }
        let excludedTabs =
            addingSplit
            ? space.tabs.compactMap { tab in
                space.split(containing: tab.id) != nil || !workspace.permitsDesktopSplitPane(tab, in: space)
                    ? tab.id : nil
            } : []
        return workflow.results(
            tabs: CommandBarResult.openTabs(
                matching: workflow.query, in: space, excluding: space.selectedTabID, splitTabIDs: excludedTabs),
            providers: CommandBarResult.providers(matching: workflow.query, from: preferences.searchProviders),
            closed: CommandBarResult.closedTabs(
                matching: workflow.query, in: workspace.archivedTabs ?? [], profileID: profileID),
            excluding: excluded, suggestions: nil)
    }

    private func canOpen(_ url: URL, workspace: Workspace) -> Bool {
        isDesktopPage(url)
            && (!(addingSplit || child != nil)
                || workspace.redirectProfile(for: url, originatingProfile: profileID, isPrivate: false) == nil)
    }

    private func navigationRow(preferences: ProfilePreferences, workspace: Workspace) -> CommandRow {
        let query = workflow.query
        if let provider = workflow.provider {
            return CommandRow(
                kind: .navigation, title: query, action: "Search \(provider.name)",
                enabled: provider.url(for: query).map { canOpen($0, workspace: workspace) } ?? false)
        }
        switch desktopNavigation(query, searchEngine: preferences.searchEngine) {
        case .page(let url):
            return CommandRow(
                kind: .navigation, title: query, action: "Open URL", enabled: canOpen(url, workspace: workspace))
        case .search(let url):
            return CommandRow(
                kind: .navigation, title: query, action: "Search the Web", enabled: canOpen(url, workspace: workspace))
        case .application, nil:
            return CommandRow(kind: .navigation, title: query, action: "Cannot Open Address", enabled: false)
        }
    }

    func visit(_ visitor: CommandBarVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting else { return }
        shownRevision = nil
        shownResults = []
        guard let revisions, let contextValues = current() else { return }
        if let historyContextRevision, historyContextRevision != revisions.context { clearHistory() }
        shownResults = results(
            workspace: contextValues.workspace, space: contextValues.space, preferences: contextValues.preferences)
        shownRevision = revisions.rows
        workflow.clampSelection(rowCount: shownResults.count)
        visiting = true
        defer { visiting = false }
        for (index, item) in shownResults.enumerated() {
            let row: CommandRow
            switch item {
            case .provider(let provider):
                row = CommandRow(
                    kind: .provider, id: provider.id.uuidString, title: provider.name,
                    action: "Press Tab to search")
            case .navigation:
                row = navigationRow(preferences: contextValues.preferences, workspace: contextValues.workspace)
            case .tab(let tab):
                row = CommandRow(
                    kind: .openTab, id: tab.id.uuidString, title: tab.displayTitle,
                    detail: CommandBarResult.displayAddress(tab.url),
                    action: addingSplit ? "Add to Split" : "Switch to Tab",
                    enabled: isDesktopPage(tab.url))
            case .closed(let tab):
                row = CommandRow(
                    kind: .closedTab, id: tab.id.uuidString, title: tab.displayTitle,
                    detail: CommandBarResult.displayAddress(tab.url), action: "Closed Tab",
                    enabled: canOpen(tab.url, workspace: contextValues.workspace))
            case .history(let match):
                row = CommandRow(
                    kind: .history, title: match.displayTitle, detail: CommandBarResult.displayAddress(match.url),
                    action: "History", enabled: canOpen(match.url, workspace: contextValues.workspace))
            case .suggestion:
                continue
            }
            row.visit(visitor, context: context, selected: index == workflow.selectedIndex)
        }
    }

    func submit(index: Int?, providerOnly: Bool) -> (Submission, String?) {
        guard !addingSplit else { return (.none, nil) }
        return resolveSubmission(index: index, providerOnly: providerOnly)
    }

    func submitSplit(index: Int?, providerOnly: Bool) -> (SplitSubmission, String?) {
        guard addingSplit, let workspace else { return (.none, nil) }
        let (kind, value) = resolveSubmission(index: index, providerOnly: providerOnly)
        guard let value else { return (.none, nil) }
        if kind == .provider { return (.provider, value) }
        do {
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

    private func resolveSubmission(index: Int?, providerOnly: Bool) -> (Submission, String?) {
        guard !visiting, let revisions, shownRevision == revisions.rows, let context = current()
        else { return (.none, nil) }
        let index = index ?? workflow.selectedIndex
        guard shownResults.indices.contains(index) else { return (.none, nil) }
        let item = shownResults[index]
        if providerOnly {
            guard case .provider = item else { return (.none, nil) }
        }
        let canNavigate = navigationRow(preferences: context.preferences, workspace: context.workspace).enabled
        switch workflow.submit(item, canNavigate: canNavigate, addingSplit: addingSplit) {
        case .none:
            if case .provider(let provider) = item {
                clearHistory()
                shownRevision = nil
                return (.provider, provider.name)
            }
            return (.none, nil)
        case .navigate(let text, _):
            switch desktopNavigation(text, searchEngine: context.preferences.searchEngine) {
            case .page(let url), .search(let url):
                guard child == nil || canOpen(url, workspace: context.workspace) else { return (.none, nil) }
                return (.navigate, url.absoluteString)
            default: return (.none, nil)
            }
        case .search(let text, let provider, _):
            let url = provider.map { $0.url(for: text) } ?? context.preferences.searchEngine.url(text)
            guard let url, isDesktopPage(url), child == nil || canOpen(url, workspace: context.workspace)
            else { return (.none, nil) }
            return (.navigate, url.absoluteString)
        case .selectTab(let tab, _):
            guard let tab = context.space.tabs.first(where: { $0.id == tab }), isDesktopPage(tab.url)
            else { return (.none, nil) }
            return (.selectTab, tab.id.uuidString)
        }
    }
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
    guard let session, let token, let profile,
        let tokenID = String(validatingCString: token).flatMap(UUID.init(uuidString:)),
        let profileID = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        count <= 0 || (urls != nil && visited != nil)
    else { return 0 }
    let bar = Unmanaged<DesktopCommandBar>.fromOpaque(session).takeUnretainedValue()
    return bar.finishHistory(token: tokenID, profile: profileID, count: Int(count)) { index in
        guard let address = urls?[index].flatMap(String.init(validatingCString:)), let time = visited?[index],
            let match = HistoryMatch(snapshot: [
                "url": address, "title": titles?[index].flatMap(String.init(validatingCString:)) ?? "", "visited": time,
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

@c(aven_core_command_submit)
public func submitCommandBar(
    _ session: UnsafeMutableRawPointer?, _ index: Int64, _ providerOnly: Int32, _ kind: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    guard let kind else { return nil }
    kind.pointee = Submission.none.rawValue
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
