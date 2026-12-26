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
    private struct TabOpener {
        let tab: UUID
        let window: UUID
        let space: UUID
        let profile: UUID
    }
    private var tabOpeners: [UUID: TabOpener] = [:]

    public init(workspace: Workspace, isPrivate: Bool = false) {
        self.workspace = workspace
        self.isPrivate = isPrivate
        if !isPrivate { self.workspace.applyStartupSelection() }
        selections[primaryWindowID] = RegularWindowSelection(workspace: self.workspace)
    }

    public func openWindow(restoring state: RegularWindowState? = nil) -> UUID {
        let snapshot = state?.applying(to: workspace) ?? workspace
        let id = openWindow(selection: snapshot, keepSelection: state != nil)
        if let state, let incoming = selections[id] {
            selections[id] = RegularWindowSelection(spaceID: state.spaceID, tabs: state.selections)
                .updating(from: workspace, to: snapshot, incoming: incoming)
        }
        return id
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

    /// A background archive must not tear down a child preview in another window.
    package func hasQuickView(for source: UUID) -> Bool {
        auxiliary.values.contains { $0.hasQuickView(for: source) }
    }

    public func closeWindow(_ window: UUID) {
        observers.removeValue(forKey: window)
        selections.removeValue(forKey: window)
        auxiliary.removeValue(forKey: window)?.shutdown()
        tabOpeners = tabOpeners.filter { $0.value.window != window }
        for id in transfers.values.filter({ $0.window == window }).map({ $0.command.tabID }) {
            invalidatePage(forTab: id)
        }
    }

    package var hasEssentialPage: (UUID) -> Bool = { _ in false }

    private func resolvingEssentials(_ snapshot: Workspace) -> Workspace {
        guard !isPrivate, snapshot.sharesEssentials || workspace.sharesEssentials else { return snapshot }
        var updated = snapshot
        updated.reconcileEssentials(from: workspace) { [self] id in
            hasEssentialPage(id) || selections.values.contains { $0.selectedTabIDs.contains(id) }
                || hasQuickView(for: id) || snapshot.tabNavigation?[id] != nil || snapshot.webKitNavigation?[id] != nil
        }
        return updated
    }

    package func updateWorkspace(_ snapshot: Workspace, in window: UUID) {
        guard selections[window] != nil else { return }
        var saved = resolvingEssentials(snapshot)
        saved.regularWindowStates = saved.regularWindowStates?.map { $0.updating(from: workspace, to: saved) }
        var next = Dictionary(
            uniqueKeysWithValues: selections.map { id, selection in
                (id, selection.updating(from: workspace, to: saved, restorePrimaryDefault: id == primaryWindowID))
            })
        next[window] = selections[window]?.updating(
            from: workspace, to: saved, incoming: RegularWindowSelection(workspace: saved),
            restorePrimaryDefault: window == primaryWindowID)
        workspace = saved
        selections = next
        publish()
    }

    package func updateWorkspace(
        _ snapshot: Workspace, in window: UUID, deselectOutside tabs: [UUID] = [],
        replacingOutside replacement: (previous: UUID, next: UUID)? = nil,
        replacingOutsideTabs replacements: [(previous: UUID, next: UUID)] = [],
        detachingLiveFolderTabs detached: Set<UUID> = [],
        refreshingSavedWindows: [UUID: UUID] = [:], persist: (Workspace) throws -> Void
    ) throws -> Bool {
        guard selections[window] != nil else { return false }
        // Most saves leave the Space list untouched. Also validate a wholly
        // managed Space if a caller omitted every retirement by mistake.
        let sameProfiles = workspace.spaces.elementsEqual(snapshot.spaces) {
            $0.id == $1.id && $0.profileID == $1.profileID
        }
        let changedProfile =
            !sameProfiles
            && workspace.spaces.contains { source in
                snapshot.spaces.contains { $0.id == source.id && $0.profileID != source.profileID }
            }
        if changedProfile || !replacements.isEmpty || !detached.isEmpty {
            // Each retiring identity is either rekeyed or detached, never both.
            guard replacement == nil, tabs.isEmpty,
                Set(replacements.map(\.previous)).count == replacements.count,
                Set(replacements.map(\.next)).count == replacements.count
            else { return false }
            var expected = Set<UUID>()
            var managed = Set<UUID>()
            for source in workspace.spaces {
                guard let target = snapshot.spaces.first(where: { $0.id == source.id }) else { continue }
                let enrolling = source.protection == nil && target.protection != nil
                guard target.profileID != source.profileID || enrolling else { continue }
                if target.profileID != source.profileID {
                    managed.formUnion(source.liveFolderTabIDs)
                    guard !target.folders.contains(where: { $0.live != nil }),
                        !target.tabs.contains(where: { $0.liveItem != nil })
                    else { return false }
                }
                expected.formUnion(source.tabs.filter { enrolling || $0.profileID == nil }.map(\.id))
            }
            guard detached == managed,
                detached.isEmpty || snapshot.spaces.allSatisfy({ detached.isDisjoint(with: $0.tabs.lazy.map(\.id)) }),
                expected.subtracting(managed) == Set(replacements.map(\.previous))
            else { return false }
            for pair in replacements {
                guard pair.previous != pair.next,
                    let source = workspace.tabLocation(pair.previous),
                    let target = snapshot.tabLocation(pair.next),
                    workspace.tabLocation(pair.next) == nil, snapshot.tabLocation(pair.previous) == nil,
                    workspace.spaces[source.space].id == snapshot.spaces[target.space].id
                else { return false }
                var original = workspace.spaces[source.space].tabs[source.tab]
                original.id = pair.next
                if workspace.spaces[source.space].protection == nil, snapshot.spaces[target.space].protection != nil {
                    original.profileID = nil
                    original.resetSharedEssentialForProfile()
                    original.essentialLink = nil
                    original.localEssentialSlot = nil
                } else {
                    original.resetSharedEssentialForProfile()
                }
                guard original == snapshot.spaces[target.space].tabs[target.tab] else { return false }
            }
        }
        let snapshot = resolvingEssentials(snapshot)
        var next = selections
        for tab in tabs + detached {
            for id in selections.keys where id != window { next[id]?.replace(tab, with: nil) }
        }
        if let replacement {
            for id in selections.keys where id != window {
                next[id]?.replace(replacement.previous, with: replacement.next)
            }
        }
        for pair in replacements {
            for id in selections.keys where id != window {
                next[id]?.replace(pair.previous, with: pair.next)
            }
        }
        let sourceSelection = next[window]
        next = Dictionary(
            uniqueKeysWithValues: next.map { id, selection in
                (id, selection.updating(from: workspace, to: snapshot, restorePrimaryDefault: id == primaryWindowID))
            })
        guard let primary = next[primaryWindowID] else { return false }
        var saved = window == primaryWindowID ? snapshot : primary.applying(to: snapshot)
        next[window] = sourceSelection?.updating(
            from: workspace, to: snapshot, incoming: RegularWindowSelection(workspace: snapshot),
            restorePrimaryDefault: window == primaryWindowID)
        if !replacements.isEmpty || !detached.isEmpty {
            saved.regularWindowStates = saved.regularWindowStates?.map { record in
                let pruned = detached.reduce(record) { $0.replacingSelection($1, with: nil) }
                return replacements.reduce(pruned) { $0.replacingSelection($1.previous, with: $1.next) }
            }
        }
        saved.regularWindowStates = saved.regularWindowStates?.map { $0.updating(from: workspace, to: saved) }
        if !refreshingSavedWindows.isEmpty {
            let refreshed = saved.regularWindowStates?.map { record in
                guard let live = refreshingSavedWindows[record.id], let selection = next[live] else { return record }
                let refreshed = selection.updating(
                    from: workspace, to: saved,
                    incoming: RegularWindowSelection(workspace: selection.applying(to: saved)))
                return RegularWindowState(id: record.id, placement: record.placement, selection: refreshed)
            }
            saved.regularWindowStates = refreshed
        }
        try persist(saved)
        workspace = saved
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

    package func transferTabs(_ plan: TabBatchTransfer.Plan, in window: UUID) {
        for tab in plan.moved { invalidatePage(forTab: tab) }
        for (previous, next) in plan.replacements {
            for id in selections.keys where id != window { selections[id]?.replace(previous, with: next) }
        }
        updateWorkspace(plan.workspace, in: window)
    }

    public func command(
        _ command: BrowserCommand, in window: UUID, context: BrowserCommandContext,
        accessibleArchiveProfiles: Set<UUID>? = nil
    ) -> BrowserCommandIntent {
        guard var snapshot = snapshot(in: window) else { return .none }
        let intent = snapshot.commandIntent(command, context: context, isPrivate: isPrivate)
        if intent == .persist {
            let accessible =
                accessibleArchiveProfiles
                ?? Set(
                    snapshot.profiles.map(\.id).filter { snapshot.protectedSpace(forProfile: $0) == nil })
            snapshot.clearArchivedTabs(in: accessible)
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

    package func recordOpener(forTab tab: UUID, opener: UUID, in window: UUID) {
        guard tab != opener, selections[window] != nil, let position = workspace.tabLocation(tab),
            let profile = workspace.profile(forTab: tab)
        else { return }
        tabOpeners[tab] = TabOpener(
            tab: opener, window: window, space: workspace.spaces[position.space].id, profile: profile)
        if self.opener(forTab: tab, in: window) == nil { tabOpeners.removeValue(forKey: tab) }
    }

    package func opener(forTab tab: UUID, in window: UUID) -> UUID? {
        guard let origin = tabOpeners[tab], origin.window == window, selections[window] != nil,
            let child = workspace.tabLocation(tab), let parent = workspace.tabLocation(origin.tab),
            child.space == parent.space, workspace.spaces[child.space].id == origin.space,
            !workspace.spaces[child.space].tabs[child.tab].pinned,
            workspace.profile(forTab: tab) == origin.profile,
            workspace.profile(forTab: origin.tab) == origin.profile
        else { return nil }
        return origin.tab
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
        tabOpeners = tabOpeners.filter { $0.key != tab && $0.value.tab != tab }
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
        tabOpeners.removeAll()
        unloads.cancelAll()
    }

    private func publish() {
        tabOpeners = tabOpeners.filter { opener(forTab: $0.key, in: $0.value.window) != nil }
        for window in Array(observers.keys) {
            if let snapshot = snapshot(in: window) { observers[window]?(snapshot) }
        }
    }
}
