import Foundation

/// Serialize commands, page events, and observation on the client’s browser executor.
public final class BrowserSession<PageID: Equatable> {
    public enum Transfer {
        case rejected(TabTransfer.Rejection), unchanged
        case requestUnload(UUID), committed(retirePage: Bool)
    }

    private struct PendingTransfer {
        let id: UUID
        let window: UUID
        let command: TabTransfer
        let page: PageID
        let source: UUID
    }

    public let primaryWindowID = UUID()
    private let isPrivate: Bool
    private var workspace: Workspace
    private var selections: [UUID: RegularWindowSelection] = [:]
    private var observers: [UUID: (Workspace) -> Void] = [:]
    private var auxiliary: [UUID: AuxiliarySessions<PageID>] = [:]
    private var unloads = TabUnloadRequests()
    private var transfers: [UUID: PendingTransfer] = [:]

    public init(workspace: Workspace, isPrivate: Bool = false) {
        self.workspace = workspace
        self.isPrivate = isPrivate
        selections[primaryWindowID] = RegularWindowSelection(workspace: workspace)
    }

    public func openWindow(restoring state: RegularWindowState? = nil) -> UUID {
        let snapshot = state?.applying(to: workspace) ?? workspace
        return openWindow(selection: snapshot, keepSelection: state != nil)
    }

    package func openWindow(selection: Workspace, keepSelection: Bool = true) -> UUID {
        let id = UUID()
        selections[id] = RegularWindowSelection(workspace: selection, keepSelection: keepSelection)
        return id
    }

    public func snapshot(in window: UUID) -> Workspace? {
        selections[window]?.applying(to: workspace)
    }

    public func observeWorkspace(in window: UUID, _ observer: ((Workspace) -> Void)?) {
        guard selections[window] != nil else { return }
        observers[window] = observer
    }

    public func auxiliarySessions(in window: UUID) -> AuxiliarySessions<PageID>? {
        guard selections[window] != nil else { return nil }
        if let existing = auxiliary[window] { return existing }
        let sessions = AuxiliarySessions<PageID>()
        auxiliary[window] = sessions
        return sessions
    }

    public func closeWindow(_ window: UUID) {
        observers.removeValue(forKey: window)
        selections.removeValue(forKey: window)
        auxiliary.removeValue(forKey: window)?.shutdown()
        for id in transfers.values.filter({ $0.window == window }).map({ $0.command.tabID }) {
            invalidatePage(forTab: id)
        }
    }

    package func updateWorkspace(_ snapshot: Workspace, in window: UUID) {
        guard selections[window] != nil else { return }
        workspace = snapshot
        selections[window] = RegularWindowSelection(workspace: snapshot)
        publish()
    }

    package func updateWorkspace(
        _ snapshot: Workspace, in window: UUID, deselectOutside tab: UUID? = nil,
        replacingOutside replacement: (previous: UUID, next: UUID)? = nil, persist: (Workspace) throws -> Void
    ) throws -> Bool {
        guard selections[window] != nil else { return false }
        var next = selections
        if let tab {
            for id in selections.keys where id != window { next[id]?.replace(tab, with: nil) }
        }
        if let replacement {
            for id in selections.keys where id != window {
                next[id]?.replace(replacement.previous, with: replacement.next)
            }
        }
        guard let primary = next[primaryWindowID] else { return false }
        let saved = window == primaryWindowID ? snapshot : primary.applying(to: snapshot)
        try persist(saved)
        workspace = saved
        next[window] = RegularWindowSelection(workspace: snapshot)
        selections = next
        publish()
        return true
    }

    package func replaceSelection(_ tab: UUID, with replacement: UUID?, outside window: UUID) {
        for id in Array(selections.keys) where id != window {
            selections[id]?.replace(tab, with: replacement)
        }
        publish()
    }

    public func transfer(_ command: TabTransfer, in window: UUID, page: PageID?) -> Transfer {
        transfer(command, in: window, page: page, approvedSource: nil)
    }

    public func command(
        _ command: BrowserCommand, in window: UUID, context: BrowserCommandContext
    ) -> BrowserCommandIntent {
        guard var snapshot = snapshot(in: window) else { return .none }
        let intent = snapshot.commandIntent(command, context: context, isPrivate: isPrivate)
        if intent == .persist {
            snapshot.archivedTabs = []
            updateWorkspace(snapshot, in: window)
        }
        return intent
    }

    @discardableResult
    public func selectTab(_ tab: UUID, in window: UUID, visitedAt date: Date) -> Bool {
        guard var snapshot = snapshot(in: window), snapshot.selectTab(tab, visitedAt: date) else { return false }
        updateWorkspace(snapshot, in: window)
        return true
    }

    public func selectSpace(_ space: UUID, in window: UUID) {
        guard var snapshot = snapshot(in: window), snapshot.spaceIndex(space) != nil else { return }
        snapshot.selectedSpaceID = space
        updateWorkspace(snapshot, in: window)
    }

    package func transfer(_ command: TabTransfer, in window: UUID, page: PageID?, approvedSource: UUID?) -> Transfer {
        guard let snapshot = snapshot(in: window) else { return .rejected(.unavailable) }
        switch command.decide(
            in: snapshot, isPrivate: isPrivate, hasLivePage: page != nil, approvedSource: approvedSource)
        {
        case .rejected(let rejection):
            return .rejected(rejection)
        case .unchanged:
            return .unchanged
        case .needsUnload(let source):
            guard let page, let id = unloads.begin(for: command.tabID) else { return .rejected(.unavailable) }
            transfers[command.tabID] = PendingTransfer(
                id: id, window: window, command: command, page: page, source: source)
            return .requestUnload(id)
        case .ready(let plan):
            guard
                let updated = plan.applying(
                    to: snapshot, replacementID: plan.replacesIdentity ? UUID() : command.tabID,
                    hasLivePage: page != nil)
            else { return .rejected(.unavailable) }
            if plan.movesBetweenSpaces { invalidatePage(forTab: command.tabID) }
            updateWorkspace(updated, in: window)
            return .committed(retirePage: plan.replacesIdentity)
        }
    }

    public func finishTransfer(_ id: UUID, forTab tab: UUID, allowed: Bool, page: PageID?) -> Transfer {
        guard let pending = transfers[tab], pending.id == id else { return .rejected(.unavailable) }
        transfers.removeValue(forKey: tab)
        guard unloads.finish(id, for: tab, allowed: allowed, samePage: page == pending.page) else {
            return .rejected(.unavailable)
        }
        return transfer(pending.command, in: pending.window, page: page, approvedSource: pending.source)
    }

    public func invalidatePage(forTab tab: UUID) {
        transfers.removeValue(forKey: tab)
        unloads.cancel(for: tab)
    }

    package var tabsAwaitingUnload: [UUID] { Array(unloads.pendingTabs) }

    package func beginUnload(forTab tab: UUID) -> UUID? { unloads.begin(for: tab) }

    package func finishUnload(_ id: UUID, forTab tab: UUID, allowed: Bool, samePage: Bool) -> Bool {
        unloads.finish(id, for: tab, allowed: allowed, samePage: samePage)
    }

    public func shutdown() {
        for sessions in auxiliary.values { sessions.shutdown() }
        auxiliary.removeAll()
        observers.removeAll()
        selections.removeAll()
        transfers.removeAll()
        unloads.cancelAll()
    }

    private func publish() {
        for window in Array(observers.keys) {
            if let snapshot = snapshot(in: window) { observers[window]?(snapshot) }
        }
    }
}
