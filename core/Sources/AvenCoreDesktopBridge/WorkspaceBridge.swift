import AvenCore
import Foundation

enum Action: Int32 {
    case addSpace, selectSpace, addTab, selectTab, updateTab, closeTab, addFolder, toggleFolder, togglePins
    case pinTab, unpinTab, makeEssential, moveTabToFolder, renameTab, setSidebarVisible, setSidebarPosition
    case returnToPinnedURL, addProfile, addTabToSplit, detachSplitPane, dissolveSplit, setSplitLayout, openInSplit
}

enum NavigationProfileDecision: Int32 {
    case invalid, allowed, profileMismatch
}

private enum RowKind: Int32 {
    case sidebar, profile, space, tab, essential, pin, folder, folderTab, divider, newTab, regular
}

private enum Flag {
    static let selected: UInt32 = 1 << 0
    static let collapsed: UInt32 = 1 << 1
    static let pinned: UInt32 = 1 << 2
    static let unsupportedNavigation: UInt32 = 1 << 3
    static let visible: UInt32 = 1 << 4
    static let right: UInt32 = 1 << 5
    static let defaultProfile: UInt32 = 1 << 6
    static let pendingWebNavigation: UInt32 = 1 << 7
}

private struct Row {
    let kind: RowKind
    var id = ""
    var containerID = ""
    var profileID = ""
    var title = ""
    var url = ""
    var icon = ""
    var flags: UInt32 = 0

    func visit(_ visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?) {
        id.withCString { id in
            containerID.withCString { container in
                profileID.withCString { profile in
                    title.withCString { title in
                        url.withCString { url in
                            icon.withCString { icon in
                                visitor(context, kind.rawValue, id, container, profile, title, url, icon, flags)
                            }
                        }
                    }
                }
            }
        }
    }
}

public typealias WorkspaceVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UInt32
    ) -> Void

final class DesktopWorkspace {
    struct Revisions {
        var rows: UInt64 = 0
        var context: UInt64 = 0
    }

    private struct CloseRoute: Equatable {
        let space: UUID
        let profile: UUID
        let url: URL
        let pinned: Bool
        let split: AvenSplit?
    }

    private struct PendingTabClose {
        let window: UUID
        let page: UUID
        let token: UUID
        let route: CloseRoute
        var routeChanged = false
    }

    private let file: WorkspaceFile
    private let session: BrowserSession<UUID>
    private weak var privateWindow: DesktopPrivateWindow?
    private var visiting = false
    private var quickView: (id: UUID, page: UUID, profile: UUID, closeRequest: UUID?)?
    private var auxiliaryPages: Set<UUID> = []
    let glances = DesktopGlances()
    private var childRevisions: [UUID: Revisions] = [:]
    private var tabCloses: [UUID: PendingTabClose] = [:]
    private(set) var revision: UInt64 = 0
    private(set) var commandContextRevision: UInt64 = 0

    init(path: String) throws {
        let file = try WorkspaceFile(path: path)
        session = BrowserSession(workspace: try file.load())
        self.file = file
    }

    var snapshot: Workspace? { session.snapshot(in: session.primaryWindowID) }

    func savePrimaryWindowPlacement(_ placement: WindowPlacement) throws {
        guard !visiting, var workspace = snapshot else { throw WorkspaceStatus.invalid }
        guard workspace.preferences?.restoreSession != false else { throw WorkspaceStatus.unsupported }
        guard workspace.primaryWindowPlacement != placement else { return }
        workspace.primaryWindowPlacement = placement
        // Geometry does not invalidate displayed command results or navigation leases.
        guard try session.updateWorkspace(workspace, in: session.primaryWindowID, persist: file.save)
        else { throw WorkspaceStatus.invalid }
    }

    func beginGlance(from child: DesktopRegularWindow?, profile: UUID, page: UUID) -> UUID? {
        let window = child?.id ?? session.primaryWindowID
        guard !visiting, child == nil || child?.owner === self, !auxiliaryPages.contains(page),
            let snapshot = session.snapshot(in: window), let space = snapshot.spaceIndex(snapshot.selectedSpaceID),
            snapshot.spaces[space].profileID == profile,
            snapshot.profiles.contains(where: { $0.id == profile }),
            case .create(let record) = snapshot.auxiliaryOpen(
                nil, profileID: profile, quickView: false, isPrivate: false, onboarding: false, webLink: false,
                existingGlances: []),
            glances.register(record.id, in: window, profile: record.profileID, page: page)
        else { return nil }
        auxiliaryPages.insert(page)
        return record.id
    }

    func glanceNavigationContext(_ id: UUID, page: UUID) -> (Workspace, AvenProfile)? {
        guard let glance = glances.openContext(for: id, page: page),
            let snapshot = session.snapshot(in: glance.window),
            let profile = snapshot.profiles.first(where: { $0.id == glance.profile })
        else { return nil }
        return (snapshot, profile)
    }

    var canChangeAuxiliarySession: Bool { !visiting }

    func openPrivateWindow(from source: DesktopRegularWindow?) throws -> DesktopPrivateWindow {
        guard !visiting, source == nil || source?.owner === self,
            let starting = commandSnapshot(in: source?.id)
        else { throw WorkspaceStatus.invalid }
        guard privateWindow == nil else { throw WorkspaceStatus.busy }
        let window = try DesktopPrivateWindow(owner: self, source: starting)
        privateWindow = window
        return window
    }

    func openRegularWindow(from source: DesktopRegularWindow?) -> DesktopRegularWindow? {
        guard !visiting, source == nil || source?.owner === self,
            let starting = session.snapshot(in: source?.id ?? session.primaryWindowID)
        else { return nil }
        let id = session.openWindow(selection: starting, keepSelection: false)
        childRevisions[id] = Revisions()
        return DesktopRegularWindow(owner: self, id: id)
    }

    func regularWindowSnapshot(_ id: UUID) -> Workspace? { session.snapshot(in: id) }

    func closeRegularWindow(_ id: UUID) {
        for tab in tabCloses.keys.filter({ tabCloses[$0]?.window == id }) {
            guard let pending = tabCloses.removeValue(forKey: tab) else { continue }
            _ = session.finishUnload(pending.token, forTab: tab, allowed: false, samePage: true)
        }
        childRevisions.removeValue(forKey: id)
        session.closeWindow(id)
    }

    func beginRegularTabClose(in window: UUID, tab: UUID, page: UUID) throws -> UUID {
        guard !visiting, let workspace = session.snapshot(in: window), let route = closeRoute(for: tab, in: workspace)
        else { throw WorkspaceStatus.invalid }
        guard !hasCloseConflict(tab, route: route), let token = session.beginUnload(forTab: tab)
        else { throw WorkspaceStatus.busy }
        tabCloses[tab] = PendingTabClose(window: window, page: page, token: token, route: route)
        return token
    }

    func finishRegularTabClose(in window: UUID, tab: UUID, page: UUID, token: UUID, allowed: Bool) throws {
        guard !visiting, let pending = tabCloses[tab], pending.window == window, pending.page == page,
            pending.token == token
        else { throw WorkspaceStatus.invalid }
        tabCloses.removeValue(forKey: tab)
        let approved = session.finishUnload(token, forTab: tab, allowed: allowed, samePage: true)
        guard allowed else { return }
        guard approved, !pending.routeChanged, let workspace = session.snapshot(in: window),
            closeRoute(for: tab, in: workspace) == pending.route
        else { throw WorkspaceStatus.invalid }
        try closeRegularTab(in: window, tab: tab, removePin: false)
    }

    func closeRegularTab(in window: UUID, tab: UUID, removePin: Bool) throws {
        guard let workspace = session.snapshot(in: window), let location = workspace.tabLocation(tab),
            let route = closeRoute(for: tab, in: workspace)
        else {
            throw WorkspaceStatus.invalid
        }
        guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
        let source = workspace.spaces[location.space].tabs[location.tab]
        guard !removePin || source.pinned else { throw WorkspaceStatus.invalid }
        try mutate(in: window, deselectOutside: source.pinned && !removePin ? tab : nil) { workspace in
            guard workspace.finishClosing(removePin ? source.removedPin() : source, selectNext: true) != nil else {
                throw WorkspaceStatus.invalid
            }
        }
    }

    fileprivate func closeUnloadedPin(_ tab: UUID) throws {
        guard let workspace = snapshot, let route = closeRoute(for: tab, in: workspace), route.split == nil
        else { throw WorkspaceStatus.invalid }
        try closeRegularTab(in: session.primaryWindowID, tab: tab, removePin: true)
    }

    fileprivate func reorderOrdinaryTab(_ tab: UUID, beside anchor: UUID, after: Bool, in spaceID: UUID) throws {
        try mutate { workspace in
            guard tab != anchor, spaceID == workspace.selectedSpaceID, let space = workspace.spaceIndex(spaceID),
                let source = closeRoute(for: tab, in: workspace), source.space == spaceID, !source.pinned,
                source.split == nil, let target = closeRoute(for: anchor, in: workspace), target.space == spaceID,
                !target.pinned, target.split == nil
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: source), !hasCloseConflict(anchor, route: target)
            else { throw WorkspaceStatus.busy }
            let rows = workspace.spaces[space].sidebarTabRows
            guard let moving = rows.firstIndex(where: { $0.id == tab }), rows[moving].pendingWebNavigation != true,
                let destination = rows.firstIndex(where: { $0.id == anchor }),
                rows[destination].pendingWebNavigation != true
            else { throw WorkspaceStatus.invalid }
            let before = after ? rows.dropFirst(destination + 1).first { $0.id != tab }?.id : anchor
            guard before != rows.dropFirst(moving + 1).first?.id else { return }
            let request = TabTransfer(
                tabID: tab, destinationID: spaceID, placement: .tabs, before: before, activate: false)
            guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true),
                !plan.replacesIdentity,
                var updated = plan.applying(to: workspace, replacementID: tab, hasLivePage: true),
                let moved = updated.tabLocation(tab)
            else { throw WorkspaceStatus.invalid }
            // A pure reorder preserves legacy metadata that a placement change clears.
            updated.spaces[moved.space].tabs[moved.tab] = rows[moving]
            workspace = updated
        }
    }

    private func closeRoute(for id: UUID, in workspace: Workspace) -> CloseRoute? {
        guard let location = workspace.tabLocation(id) else { return nil }
        let space = workspace.spaces[location.space]
        let tab = space.tabs[location.tab]
        return CloseRoute(
            space: space.id, profile: tab.profileID ?? space.profileID, url: tab.url, pinned: tab.pinned,
            split: space.split(containing: id))
    }

    private func hasCloseConflict(_ id: UUID, route: CloseRoute) -> Bool {
        ownsQuickView(id) || tabCloses[id] != nil
            || route.split?.tabIDs.contains(where: { tabCloses[$0] != nil }) == true
    }

    private func ownsQuickView(_ tab: UUID) -> Bool {
        guard let preview = quickView, let lifecycle = session.auxiliarySessions(in: session.primaryWindowID)
        else { return false }
        return lifecycle.owner(of: preview.id) == tab
    }

    func commandSnapshot(in child: UUID?) -> Workspace? {
        session.snapshot(in: child ?? session.primaryWindowID)
    }

    func commandRevisions(in child: UUID?) -> Revisions? {
        if let child { return childRevisions[child] }
        return Revisions(rows: revision, context: commandContextRevision)
    }

    func selectRegularWindow(id: UUID, action value: Int32, target: String) throws {
        guard let action = Action(rawValue: value), action == .selectSpace || action == .selectTab
        else { throw WorkspaceStatus.invalid }
        _ = try mutate(in: id) { workspace in
            try apply(action, id: target, value: "", argument: "", workspace: &workspace)
        }
    }

    func applyRegularWindowNavigation(
        in child: UUID, action value: Int32, id: String, address: String, title: String, profile: UUID
    ) throws -> UUID? {
        guard let action = Action(rawValue: value), action == .addTab || action == .updateTab
        else { throw WorkspaceStatus.invalid }
        return try mutate(in: child) { workspace in
            guard let target = UUID(uuidString: id), action == .updateTab || target == workspace.selectedSpaceID
            else { throw WorkspaceStatus.invalid }
            let tab = action == .updateTab ? target : nil
            if let tab, address.isEmpty {
                guard let expected = workspace.profile(forTab: tab) else { throw WorkspaceStatus.invalid }
                guard expected == profile else { throw WorkspaceStatus.unsupported }
            } else {
                let url = try browserURL(address)
                switch navigationProfile(in: workspace, url: url, contextProfile: profile, tab: tab) {
                case .allowed: break
                case .invalid: throw WorkspaceStatus.invalid
                case .profileMismatch: throw WorkspaceStatus.unsupported
                }
            }
            return try apply(action, id: id, value: address, argument: title, workspace: &workspace)
        }
    }

    func beginQuickView(source: UUID, page: UUID, profile: UUID) -> UUID? {
        guard !visiting, quickView == nil, !auxiliaryPages.contains(page), tabCloses[source] == nil,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID)
        else { return nil }
        let id = UUID()
        guard lifecycle.register(id, kind: .quickView(source: source)) else { return nil }
        quickView = (id, page, profile, nil)
        auxiliaryPages.insert(page)
        return id
    }

    func requestQuickViewClose(id: UUID, page: UUID) -> UUID? {
        guard !visiting, quickView?.id == id, quickView?.page == page,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID),
            case .approve(let request) = lifecycle.requestClose(id, page: page)
        else { return nil }
        quickView?.closeRequest = request
        return request
    }

    func finishQuickViewClose(id: UUID, page: UUID, request: UUID, closed: Bool) -> Bool {
        guard !visiting, quickView?.id == id, quickView?.page == page, quickView?.closeRequest == request,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID)
        else { return false }
        let approved = lifecycle.approveClose(request, session: id, allowed: closed, page: page)
        if !closed {
            quickView?.closeRequest = nil
            return !lifecycle.isClosing(id)
        }
        guard approved, lifecycle.commitClose(request, session: id, page: page) else { return false }
        quickView = nil
        return true
    }

    func discardQuickView(id: UUID, page: UUID) -> Bool {
        guard !visiting, quickView?.id == id, quickView?.page == page,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID), !lifecycle.isClosing(id)
        else { return false }
        lifecycle.remove(id)
        quickView = nil
        return true
    }

    func promoteQuickView(id: UUID, page: UUID, profile: UUID, address: String, title: String) throws -> UUID {
        guard !visiting, let preview = quickView, preview.id == id, preview.page == page,
            preview.closeRequest == nil,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID), lifecycle.quickViewID == id,
            !lifecycle.isClosing(id), let source = lifecycle.owner(of: id)
        else { throw WorkspaceStatus.invalid }

        try mutate { workspace in
            guard let active = workspace.spaceIndex(workspace.selectedSpaceID),
                workspace.spaces[active].visibleTabIDs.contains(source)
            else { throw WorkspaceStatus.invalid }
            guard profile == preview.profile, workspace.profile(forTab: source) == profile else {
                throw WorkspaceStatus.unsupported
            }
            let url = try browserURL(address)
            let binding = workspace.websiteProfile(for: url, isPrivate: false)
            let record = GlanceRecord(url: url, title: title, profileID: profile)
            guard let destination = workspace.maximizeDestination(for: record, isPrivate: false),
                case .adopt = AuxiliaryBrowsing.promotion(
                    sourceProfile: profile, destinationProfile: binding ?? destination.profileID,
                    isQuickView: true, isMaximized: true)
            else { throw WorkspaceStatus.unsupported }
            let now = Date()
            guard
                workspace.adoptAuxiliaryTab(
                    id, url: url, title: title, profile: profile, inSpace: destination.id, isPrivate: false,
                    visitedAt: now),
                workspace.selectTab(id, visitedAt: now)
            else { throw WorkspaceStatus.invalid }
        }
        lifecycle.remove(id)
        quickView = nil
        return id
    }

    fileprivate func apply(_ action: Action, id: String, value: String, argument: String) throws -> UUID? {
        try mutate { workspace in
            try apply(action, id: id, value: value, argument: argument, workspace: &workspace)
        }
    }

    func mutate<Result>(_ change: (inout Workspace) throws -> Result) throws -> Result {
        try mutate(in: session.primaryWindowID, change)
    }

    private func mutate<Result>(
        in window: UUID, deselectOutside tab: UUID? = nil,
        replacingOutside: ((Result) -> (previous: UUID, next: UUID))? = nil,
        _ change: (inout Workspace) throws -> Result
    ) throws -> Result {
        guard !visiting, var workspace = session.snapshot(in: window), let primary = snapshot
        else { throw WorkspaceStatus.invalid }
        let previous = workspace
        let result = try change(&workspace)
        if workspace != previous || tab != nil {
            workspace.pruneSavedNavigation()
            let isPrimary = window == session.primaryWindowID
            var affectedChildren = isPrimary ? [UUID: Workspace]() : [window: previous]
            let updated = try session.updateWorkspace(
                workspace, in: window, deselectOutside: tab, replacingOutside: replacingOutside?(result)
            ) { canonical in
                if isPrimary || canonical != primary || tab != nil {
                    for child in childRevisions.keys where child != window {
                        affectedChildren[child] = session.snapshot(in: child)
                    }
                }
                if isPrimary || canonical != primary { try file.save(canonical) }
            }
            guard updated, let newPrimary = snapshot
            else { throw WorkspaceStatus.invalid }
            for (id, pending) in tabCloses where closeRoute(for: id, in: newPrimary) != pending.route {
                tabCloses[id]?.routeChanged = true
            }
            if commandContext(primary) != commandContext(newPrimary) { commandContextRevision &+= 1 }
            if isPrimary || primary != newPrimary { revision &+= 1 }
            for (child, before) in affectedChildren {
                guard let after = session.snapshot(in: child) else { continue }
                if commandContext(before) != commandContext(after) { childRevisions[child]?.context &+= 1 }
                if commandRowsChanged(from: before, to: after) { childRevisions[child]?.rows &+= 1 }
            }
        }
        return result
    }

    private func commandContext(_ workspace: Workspace) -> (UUID, UUID?, UUID?, UUID?, [UUID], UUID?) {
        let space = workspace.spaceIndex(workspace.selectedSpaceID).map { workspace.spaces[$0] }
        let tab = space?.selectedTabID
        return (
            workspace.selectedSpaceID, space?.profileID, tab, tab.flatMap(workspace.profile(forTab:)),
            space?.visibleTabIDs ?? [], space?.activeSplit?.anchor
        )
    }

    private func commandRowsChanged(from previous: Workspace, to current: Workspace) -> Bool {
        if commandContext(previous) != commandContext(current) || previous.websiteProfiles != current.websiteProfiles {
            return true
        }
        guard let before = previous.spaceIndex(previous.selectedSpaceID),
            let after = current.spaceIndex(current.selectedSpaceID)
        else { return false }
        let space = current.spaces[after]
        if previous.spaces[before].tabs != space.tabs { return true }
        let selectedProfile = space.selectedTabID.flatMap(current.profile(forTab:)) ?? space.profileID
        let scoped: (UUID) -> Bool = { $0 == space.profileID || $0 == selectedProfile }
        return previous.profiles.filter { scoped($0.id) } != current.profiles.filter { scoped($0.id) }
            || (previous.archivedTabs ?? []).filter { scoped($0.profileID) }
                != (current.archivedTabs ?? []).filter { scoped($0.profileID) }
    }

    private func apply(
        _ action: Action, id: String, value: String, argument: String, workspace: inout Workspace
    ) throws -> UUID? {
        guard let active = workspace.spaceIndex(workspace.selectedSpaceID) else { throw WorkspaceStatus.invalid }
        switch action {
        case .addSpace:
            let profile = id.isEmpty ? workspace.spaces[active].profileID : UUID(uuidString: id)
            guard let profile, let space = workspace.addSpace(name: value, profileID: profile, isPrivate: false)
            else { throw WorkspaceStatus.invalid }
            workspace.selectedSpaceID = space
            return space
        case .addProfile:
            guard id.isEmpty, argument.isEmpty,
                let profile = workspace.addProfile(name: value, icon: nil, isPrivate: false)
            else { throw WorkspaceStatus.invalid }
            return profile.id
        case .selectSpace:
            guard let space = UUID(uuidString: id), workspace.spaceIndex(space) != nil
            else { throw WorkspaceStatus.invalid }
            workspace.selectedSpaceID = space
        case .addTab:
            let url = try browserURL(value)
            return try workspace.addDesktopTab(url, title: argument, in: active, isPrivate: false)
        case .selectTab:
            guard let tab = UUID(uuidString: id), workspace.selectTab(tab, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
        case .updateTab:
            guard let tab = UUID(uuidString: id) else { throw WorkspaceStatus.invalid }
            let url = value.isEmpty ? nil : try browserURL(value)
            try workspace.updateDesktopTab(tab, url: url, title: argument, isPrivate: false)
        case .closeTab:
            guard let tab = UUID(uuidString: id), let route = closeRoute(for: tab, in: workspace),
                let location = workspace.tabLocation(tab)
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.unsupported }
            guard
                workspace.finishClosing(workspace.spaces[location.space].tabs[location.tab], selectNext: true) != nil
            else { throw WorkspaceStatus.invalid }
        case .addFolder:
            guard workspace.addFolder(name: value, inSpace: nil, isPrivate: false),
                let folder = workspace.spaces[active].folders.last
            else { throw WorkspaceStatus.invalid }
            return folder.id
        case .toggleFolder:
            guard let folder = UUID(uuidString: id), workspace.toggleFolder(folder, inSpace: nil)
            else { throw WorkspaceStatus.invalid }
        case .togglePins:
            guard workspace.togglePinnedSection(inSpace: nil) else { throw WorkspaceStatus.invalid }
        case .pinTab, .unpinTab, .makeEssential, .moveTabToFolder:
            guard let tab = UUID(uuidString: id), let position = workspace.tabLocation(tab)
            else { throw WorkspaceStatus.invalid }
            let placement: TabPlacement
            switch action {
            case .pinTab: placement = .pins
            case .unpinTab: placement = .tabs
            case .makeEssential: placement = .essentials
            default:
                guard let folder = UUID(uuidString: value) else { throw WorkspaceStatus.invalid }
                placement = .folder(folder)
            }
            try move(tab, to: placement, in: position.space, workspace: &workspace)
        case .renameTab:
            guard let tab = UUID(uuidString: id), workspace.renameTab(tab, name: value)
            else { throw WorkspaceStatus.invalid }
        case .setSidebarVisible:
            guard value == "true" || value == "false" else { throw WorkspaceStatus.invalid }
            workspace.sidebarVisible = value == "true"
        case .setSidebarPosition:
            guard let position = SidebarPosition(rawValue: value) else { throw WorkspaceStatus.invalid }
            workspace.sidebarPosition = position
        case .returnToPinnedURL:
            guard let tab = UUID(uuidString: id), let position = workspace.tabLocation(tab),
                let url = workspace.spaces[position.space].tabs[position.tab].pinnedDestination
            else { throw WorkspaceStatus.invalid }
            let safeURL = try browserURL(url.absoluteString)
            guard
                case .load(let binding) = workspace.navigationAction(
                    tab: tab, to: safeURL, originatingProfile: nil, isPrivate: false)
            else { throw WorkspaceStatus.unsupported }
            workspace.prepareNavigation(tab: tab, url: safeURL, binding: binding, updatesURL: true, visitedAt: Date())
            _ = workspace.selectTab(tab, visitedAt: Date())
        case .addTabToSplit:
            guard let candidate = UUID(uuidString: id),
                let anchor = value.isEmpty ? workspace.spaces[active].selectedTabID : UUID(uuidString: value)
            else { throw WorkspaceStatus.invalid }
            try workspace.addDesktopSplitPane(candidate, beside: anchor, layout: argument, in: active)
        case .openInSplit:
            guard value.isEmpty, argument.isEmpty, let tab = UUID(uuidString: id)
            else { throw WorkspaceStatus.invalid }
            return try workspace.openDesktopSplit(tab, in: active)
        case .detachSplitPane:
            guard value.isEmpty, argument.isEmpty, let pane = UUID(uuidString: id),
                let remaining = workspace.spaces[active].removeSplitTab(pane)
            else { throw WorkspaceStatus.invalid }
            if workspace.spaces[active].selectedTabID == pane {
                _ = workspace.selectTab(remaining, visitedAt: Date())
            }
        case .dissolveSplit:
            guard value.isEmpty, argument.isEmpty, let group = UUID(uuidString: id),
                workspace.spaces[active].splits.contains(where: { $0.id == group }),
                workspace.dissolveSplit(group, inSpace: workspace.spaces[active].id)
            else { throw WorkspaceStatus.invalid }
        case .setSplitLayout:
            guard argument.isEmpty, let group = UUID(uuidString: id), let layout = SplitLayout(rawValue: value),
                let split = workspace.spaces[active].splits.first(where: { $0.id == group }),
                workspace.spaces[active].applySplit(
                    split.tabIDs, layout: layout, focus: split.anchor, beside: split.anchor)
            else { throw WorkspaceStatus.invalid }
        }
        return nil
    }

    private func move(_ tab: UUID, to placement: TabPlacement, in space: Int, workspace: inout Workspace) throws {
        let request = TabTransfer(
            tabID: tab, destinationID: workspace.spaces[space].id, placement: placement, before: nil, activate: false)
        switch request.decide(in: workspace, isPrivate: false, hasLivePage: true) {
        case .ready(let plan):
            guard !plan.replacesIdentity,
                let updated = plan.applying(to: workspace, replacementID: tab, hasLivePage: true)
            else { throw WorkspaceStatus.unsupported }
            workspace = updated
        case .unchanged: break
        case .rejected(.unavailable): throw WorkspaceStatus.invalid
        case .rejected(.essentialsFull), .needsUnload: throw WorkspaceStatus.unsupported
        }
    }

    func checkNavigationProfile(
        url: String, contextProfile: UUID, tab: UUID?, in child: UUID? = nil
    ) -> NavigationProfileDecision {
        guard let workspace = commandSnapshot(in: child), let url = try? browserURL(url)
        else { return .invalid }
        return navigationProfile(in: workspace, url: url, contextProfile: contextProfile, tab: tab)
    }

    func prepareProfileReplacement(_ request: DesktopProfileReplacement, from child: DesktopRegularWindow?) throws
        -> UUID
    {
        guard !visiting, child == nil || child?.owner === self,
            let workspace = commandSnapshot(in: child?.id)
        else { throw WorkspaceStatus.invalid }
        return try profileReplacementTarget(request, in: workspace)
    }

    func commitProfileReplacement(
        _ request: DesktopProfileReplacement, from child: DesktopRegularWindow?, verifiedTarget: UUID
    ) throws -> UUID {
        guard child == nil || child?.owner === self else { throw WorkspaceStatus.invalid }
        return try mutate(
            in: child?.id ?? session.primaryWindowID, replacingOutside: { (request.tab, $0) }
        ) { workspace in
            let target = try profileReplacementTarget(request, in: workspace)
            guard target == verifiedTarget else { throw WorkspaceStatus.unsupported }
            guard
                let replacement = workspace.replaceNavigationTab(
                    request.tab, url: request.destination, profile: target, webLink: true, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
            workspace.regularWindowStates = workspace.regularWindowStates?.map {
                $0.replacingSelection(request.tab, with: replacement.id)
            }
            return replacement.id
        }
    }

    func acknowledgeProfileReplacement(
        _ request: DesktopProfileReplacement, from child: DesktopRegularWindow?, title: String
    ) throws {
        guard child == nil || child?.owner === self else { throw WorkspaceStatus.invalid }
        try mutate(in: child?.id ?? session.primaryWindowID) { workspace in
            guard let position = workspace.tabLocation(request.tab),
                workspace.spaces[position.space].id == request.space
            else { throw WorkspaceStatus.invalid }
            let tab = workspace.spaces[position.space].tabs[position.tab]
            guard tab.pendingWebNavigation == true, tab.url.absoluteString == request.sourceAddress
            else { throw WorkspaceStatus.invalid }
            guard WebsiteProfile.host(of: request.destination) != nil,
                navigationProfile(
                    in: workspace, url: request.destination, contextProfile: request.profile, tab: request.tab)
                    == .allowed
            else { throw WorkspaceStatus.unsupported }
            let committed = PageNavigationSnapshot(
                url: request.destination, committedURL: request.destination, title: title, favicon: nil,
                muted: tab.muted ?? false, loading: false, failed: false, history: nil)
            guard workspace.updateNavigation(tab: request.tab, from: committed, isPrivate: false, restoreSession: false)
            else { throw WorkspaceStatus.invalid }
        }
    }

    private func profileReplacementTarget(_ request: DesktopProfileReplacement, in workspace: Workspace) throws
        -> UUID
    {
        guard request.space == workspace.selectedSpaceID,
            let route = closeRoute(for: request.tab, in: workspace), route.space == request.space,
            route.url.absoluteString == request.sourceAddress, route.profile == request.profile,
            workspace.profiles.contains(where: { $0.id == request.profile })
        else { throw WorkspaceStatus.invalid }
        guard !hasCloseConflict(request.tab, route: route) else { throw WorkspaceStatus.busy }
        guard
            case .replace(let target) = workspace.navigationAction(
                tab: request.tab, to: request.destination, originatingProfile: request.profile, isPrivate: false),
            workspace.profiles.contains(where: { $0.id == target })
        else { throw WorkspaceStatus.unsupported }
        return target
    }

    private func navigationProfile(
        in workspace: Workspace, url: URL, contextProfile: UUID, tab: UUID?
    ) -> NavigationProfileDecision {
        guard workspace.profiles.contains(where: { $0.id == contextProfile }) else { return .invalid }
        if let tab {
            guard let expected = workspace.profile(forTab: tab) else { return .invalid }
            guard expected == contextProfile else { return .profileMismatch }
            switch workspace.navigationAction(tab: tab, to: url, originatingProfile: contextProfile, isPrivate: false) {
            case .load: return .allowed
            case .replace: return .profileMismatch
            case nil: return .invalid
            }
        }
        guard let active = workspace.spaceIndex(workspace.selectedSpaceID) else { return .invalid }
        guard workspace.spaces[active].profileID == contextProfile,
            workspace.redirectProfile(for: url, originatingProfile: contextProfile, isPrivate: false) == nil
        else { return .profileMismatch }
        return .allowed
    }

    func visitSnapshot(in child: UUID? = nil, _ visit: (Workspace) -> Void) {
        guard !visiting, let workspace = commandSnapshot(in: child) else { return }
        visiting = true
        defer { visiting = false }
        visit(workspace)
    }

    func visit(_ visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?, in child: UUID? = nil) {
        visitSnapshot(in: child) { $0.visitDesktopRows(visitor, context: context) }
    }
}

extension Workspace {
    func visitDesktopRows(_ visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?) {
        let visible = sidebarVisible != false
        let right = sidebarPosition == .right
        Row(kind: .sidebar, flags: (visible ? Flag.visible : 0) | (right ? Flag.right : 0))
            .visit(visitor, context: context)
        for (index, profile) in profiles.enumerated() {
            Row(
                kind: .profile, id: profile.id.uuidString, title: profile.name, icon: profile.icon ?? "",
                flags: index == 0 ? Flag.defaultProfile : 0
            ).visit(visitor, context: context)
        }
        for space in spaces {
            let active = space.id == selectedSpaceID
            Row(
                kind: .space, id: space.id.uuidString, profileID: space.profileID.uuidString, title: space.name,
                icon: space.symbol, flags: (active ? Flag.selected : 0) | (space.pinsCollapsed ? Flag.collapsed : 0)
            )
            .visit(visitor, context: context)
            for tab in space.tabs {
                row(for: tab, in: space, kind: .tab).visit(visitor, context: context)
            }
            if active { visitSidebar(space, visitor: visitor, context: context) }
        }
    }

    private func visitSidebar(_ space: AvenSpace, visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?) {
        for tab in space.standaloneTabs where tab.isEssential {
            row(for: tab, in: space, kind: .essential).visit(visitor, context: context)
        }
        let tabs = Dictionary(uniqueKeysWithValues: space.tabs.map { ($0.id, $0) })
        let folders = Dictionary(uniqueKeysWithValues: space.folders.map { ($0.id, $0) })
        for item in SidebarRows(space: space, manager: false).items {
            let row: Row
            switch item {
            case .tab(let id):
                guard let tab = tabs[id] else { continue }
                let kind: RowKind =
                    space.split(containing: id) != nil
                    ? .regular
                    : tab.folderID != nil ? .folderTab : tab.pinned ? .pin : .regular
                row = self.row(for: tab, in: space, kind: kind)
            case .folder(let id):
                guard let folder = folders[id] else { continue }
                row = Row(
                    kind: .folder, id: id.uuidString, containerID: space.id.uuidString, title: folder.name,
                    icon: folder.icon, flags: folder.collapsed ? Flag.collapsed : 0)
            case .pinsEnd: continue
            case .divider: row = Row(kind: .divider, containerID: space.id.uuidString)
            case .newTab: row = Row(kind: .newTab, containerID: space.id.uuidString)
            }
            row.visit(visitor, context: context)
        }
    }

    private func row(for tab: AvenTab, in space: AvenSpace, kind: RowKind) -> Row {
        let flags =
            (tab.id == space.selectedTabID ? Flag.selected : 0) | (tab.pinned ? Flag.pinned : 0)
            | (isDesktopPage(tab.url) ? 0 : Flag.unsupportedNavigation)
            | (tab.pendingWebNavigation == true ? Flag.pendingWebNavigation : 0)
        return Row(
            kind: kind, id: tab.id.uuidString,
            containerID: (kind == .folderTab ? tab.folderID : nil)?.uuidString ?? space.id.uuidString,
            profileID: (tab.profileID ?? space.profileID).uuidString, title: tab.displayTitle,
            url: tab.url.absoluteString, icon: tab.icon ?? "", flags: flags)
    }
}

func outcome(
    _ result: WorkspaceStatus, status: UnsafeMutablePointer<Int32>?,
    error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) {
    status?.pointee = result.rawValue
    error?.pointee = result == .ok ? nil : copyString(result.message)
}

@c(aven_core_workspace_open)
public func openWorkspace(
    _ path: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutableRawPointer? {
    guard let path, let value = String(validatingCString: path), !value.isEmpty else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let workspace = try DesktopWorkspace(path: value)
        outcome(.ok, status: status, error: error)
        return Unmanaged.passRetained(workspace).toOpaque()
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_close)
public func closeWorkspace(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopWorkspace>.fromOpaque(handle).release() }
}

@c(aven_core_workspace_pinned_return_url)
public func workspacePinnedReturnURL(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ tab: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
        let tab, let tabID = String(validatingCString: tab).flatMap(UUID.init(uuidString:)),
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot,
        workspace.selectedSpaceID == spaceID, let position = workspace.tabLocation(tabID)
    else { return nil }
    let owner = workspace.spaces[position.space]
    let pin = owner.tabs[position.tab]
    guard owner.id == spaceID, !pin.isEssential, owner.split(containing: tabID) == nil,
        pin.isAwayFromPinnedURL, let destination = pin.pinnedDestination, isDesktopPage(destination)
    else { return nil }
    return copyString(destination.absoluteString)
}

@c(aven_core_workspace_close_unloaded_pin)
public func closeWorkspaceUnloadedPin(
    _ handle: UnsafeMutableRawPointer?, _ tab: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    guard let handle, let tab, let id = String(validatingCString: tab).flatMap(UUID.init(uuidString:)) else {
        outcome(.invalid, status: &status, error: error)
        return status
    }
    let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    do {
        try workspace.closeUnloadedPin(id)
        outcome(.ok, status: &status, error: error)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}

@c(aven_core_workspace_visit)
public func visitWorkspace(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: WorkspaceVisitor?
) {
    guard let handle, let visitor else { return }
    Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().visit(visitor, context: context)
}

@c(aven_core_workspace_check_navigation_profile)
public func checkWorkspaceNavigationProfile(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ contextProfile: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle else { return NavigationProfileDecision.invalid.rawValue }
    let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return desktopNavigationProfile(workspace, address: address, profile: contextProfile, tab: tab)
}

func desktopNavigationProfile(
    _ workspace: DesktopWorkspace, address: UnsafePointer<CChar>?, profile: UnsafePointer<CChar>?,
    tab: UnsafePointer<CChar>?, child: UUID? = nil
) -> Int32 {
    guard let address, let url = String(validatingCString: address),
        let profile, let contextID = String(validatingCString: profile).flatMap(UUID.init(uuidString:))
    else { return NavigationProfileDecision.invalid.rawValue }
    let tabID: UUID?
    if let tab, tab.pointee != 0 {
        guard let id = String(validatingCString: tab).flatMap(UUID.init(uuidString:))
        else { return NavigationProfileDecision.invalid.rawValue }
        tabID = id
    } else {
        tabID = nil
    }
    return workspace.checkNavigationProfile(url: url, contextProfile: contextID, tab: tabID, in: child).rawValue
}

func argumentText(_ input: UnsafePointer<CChar>?) -> String? {
    if let input { return String(validatingCString: input) }
    return ""
}

@c(aven_core_workspace_reorder_ordinary_tab)
public func reorderDesktopOrdinaryTab(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ tab: UnsafePointer<CChar>?,
    _ anchor: UnsafePointer<CChar>?, _ after: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let handle, let space = argumentText(space).flatMap(UUID.init(uuidString:)),
            let tab = argumentText(tab).flatMap(UUID.init(uuidString:)),
            let anchor = argumentText(anchor).flatMap(UUID.init(uuidString:)), after == 0 || after == 1
        else { throw WorkspaceStatus.invalid }
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try workspace.reorderOrdinaryTab(tab, beside: anchor, after: after == 1, in: space)
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

@c(aven_core_workspace_apply)
public func applyWorkspace(
    _ handle: UnsafeMutableRawPointer?, _ action: Int32, _ id: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?,
    _ argument: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let action = Action(rawValue: action), let id = argumentText(id),
        let value = argumentText(value), let argument = argumentText(argument)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let result = try workspace.apply(action, id: id, value: value, argument: argument)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}
