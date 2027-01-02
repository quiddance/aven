import AvenCore
import Foundation

enum Action: Int32 {
    case addSpace, selectSpace, addTab, selectTab, updateTab, closeTab, addFolder, toggleFolder, togglePins
    case pinTab, unpinTab, makeEssential, moveTabToFolder, renameTab, setSidebarVisible, setSidebarPosition
    case returnToPinnedURL, addProfile, addTabToSplit, detachSplitPane, dissolveSplit, setSplitLayout, openInSplit
    case openPickedFile
}

enum NavigationProfileDecision: Int32 {
    case invalid, allowed, profileMismatch
}

private enum RowKind: Int32 {
    case sidebar, profile, space, tab, essential, pin, folder, folderTab, divider, newTab, regular
}

extension AvenFolder {
    func desktopDisclosure(in rows: SidebarRows) -> UInt32 {
        desktopFolderFlags | (rows.partialFolders.contains(id) ? Flag.collapsed : 0)
    }

    var desktopFolderFlags: UInt32 {
        (collapsed ? Flag.collapsed : 0) | (live != nil ? 1 << 13 : 0)
    }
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
    static let muted: UInt32 = 1 << 8
    static let pickedLocalFile: UInt32 = 1 << 14
    static let essentialTab: UInt32 = 1 << 17
    static let folio: UInt32 = 1 << 18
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

    func visitFolder(_ visitor: FolderVisitor, context: UnsafeMutableRawPointer?, visited: TimeInterval? = nil) {
        id.withCString { id in
            containerID.withCString { container in
                profileID.withCString { profile in
                    title.withCString { title in
                        url.withCString { url in
                            icon.withCString { icon in
                                visitor(
                                    context, kind.rawValue, id, container, profile, title, url, icon, flags,
                                    visited == nil ? 0 : 1, visited ?? 0)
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

public typealias FolderVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UInt32, Int32, Double
    ) -> Void

extension AvenTab {
    func desktopFolderTitle(in id: UUID, paths: FolderTree) -> String {
        folderID.flatMap { parent in
            parent == id ? nil : paths.label(parent) + " › " + displayTitle
        } ?? displayTitle
    }
}

final class DesktopWorkspace {
    struct Revisions {
        var rows: UInt64 = 0
        var context: UInt64 = 0
        weak var window: DesktopRegularWindow?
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

    let file: WorkspaceFile
    let integrations = DesktopIntegrations()
    var onboarding = DesktopOnboarding()
    private let session: BrowserSession<UUID>
    private weak var privateWindow: DesktopPrivateWindow?
    var visiting = false
    private var quickViews: [UUID: (window: UUID, source: UUID, page: UUID, profile: UUID, closeRequest: UUID?)] = [:]
    private var auxiliaryPages: Set<UUID> = []
    let glances = DesktopGlances()
    var deviceCaptures = DesktopDeviceCaptures()
    private var childRevisions: [UUID: Revisions] = [:]
    private var tabCloses: [UUID: PendingTabClose] = [:]
    struct SpaceProfilePlan {
        let token: UInt64
        let revision: UInt64
        let rows: UInt64
        let original: Workspace
        let updated: Workspace
        let space: UUID
        let profile: UUID
        let replacements: [(previous: UUID, next: UUID)]
        var operation: DesktopSpaceChangeOperation = .profile
        var protection: SpaceProtectionSettings?
        var retiring: [UUID] = []
        var detachedLiveFolderTabs: Set<UUID> {
            guard operation == .profile || operation == .protectSpace else { return [] }
            return Set(retiring).subtracting(replacements.map(\.previous))
        }
        var selection: DesktopSidebarBatch?
        var grouping: (source: UUID, moving: UUID, anchor: UUID)?
        var transferReplacement: (previous: UUID, next: UUID)?
    }
    var spaceProfilePlans: [UUID: SpaceProfilePlan] = [:]
    var nextSpaceProfileToken: UInt64 = 0
    private var archiveIconIndex: [UUID: Int]?
    private(set) var revision: UInt64 = 0 {
        didSet { archiveIconIndex = nil }
    }
    private(set) var commandContextRevision: UInt64 = 0
    private(set) var protectedAccessRevision: UInt64 = 0
    var protectedAccess = ProtectedSpaceAccess()
    let supportsProtection: Bool
    let supportsEncryptedStorage: Bool
    private(set) var protectionReady = false
    var spaceAuthentication: DesktopSpaceAuthentication?

    init(path: String, supportsProtection: Bool = false, encrypted: Bool = false) throws {
        self.supportsProtection = supportsProtection
        supportsEncryptedStorage = encrypted
        let file = try WorkspaceFile(path: path, supportsProtection: supportsProtection, encrypted: encrypted)
        session = BrowserSession(workspace: try file.load())
        self.file = file
    }

    private(set) var essentialPagesBound = false

    func bindEssentialPages(_ loaded: @escaping (UUID) -> Bool) {
        session.hasEssentialPage = loaded
        essentialPagesBound = true
    }

    var rawSnapshot: Workspace? { session.snapshot(in: session.primaryWindowID) }
    var snapshot: Workspace? { rawSnapshot.map(protectedAccess.presentation) }
    var primaryWindowID: UUID { session.primaryWindowID }

    func enableProtection() throws {
        guard !visiting, supportsProtection else { throw WorkspaceStatus.unsupported }
        try file.enableProtectionPersistence()
        protectionReady = true
    }

    func savePrimaryWindowPlacement(_ placement: WindowPlacement) throws {
        guard !visiting, var workspace = rawSnapshot else { throw WorkspaceStatus.invalid }
        guard workspace.preferences?.restoreSession != false else { throw WorkspaceStatus.unsupported }
        guard workspace.primaryWindowPlacement != placement else { return }
        workspace.primaryWindowPlacement = placement
        // Geometry does not invalidate displayed command results or navigation leases.
        guard try session.updateWorkspace(workspace, in: session.primaryWindowID, persist: file.save)
        else { throw WorkspaceStatus.invalid }
    }

    func beginGlance(
        from child: DesktopRegularWindow?, profile: UUID, page: UUID, independent: Bool = false, externalURL: URL? = nil
    ) -> UUID? {
        let window = child?.id ?? session.primaryWindowID
        guard !visiting, child == nil || child?.owner === self, !auxiliaryPages.contains(page),
            profileIsAccessible(profile),
            let snapshot = (externalURL == nil ? commandSnapshot(in: window) : rawCommandSnapshot(in: window)),
            let space = snapshot.spaceIndex(snapshot.selectedSpaceID),
            (externalURL != nil || snapshot.spaces[space].profileID == profile),
            snapshot.profiles.contains(where: { $0.id == profile }),
            case .create(let record) = snapshot.auxiliaryOpen(
                externalURL, profileID: profile, quickView: false, isPrivate: false, onboarding: false,
                webLink: externalURL != nil, existingGlances: []),
            record.profileID == profile,
            glances.register(
                record.id, in: window, profile: record.profileID, page: page, independent: independent, record: record)
        else { return nil }
        auxiliaryPages.insert(page)
        return record.id
    }

    func beginGlanceLink(_ plan: DesktopGlanceLinkPlan, page: UUID) -> UUID? {
        guard plan.owner === self, plan.valid(), !auxiliaryPages.contains(page),
            let source = glances.openContext(for: plan.ownerID, page: plan.ownerPage),
            glances.register(
                plan.record.id, in: source.window, profile: plan.record.profileID, page: page,
                independent: true, record: plan.record,
                kind: plan.quickView ? .quickView(source: plan.ownerID) : .glance(source: nil))
        else { return nil }
        auxiliaryPages.insert(page)
        plan.consumed = true
        return plan.record.id
    }

    func beginGlanceFromGlance(_ id: UUID, page: UUID, profile: UUID, newPage: UUID) -> UUID? {
        guard !visiting, !auxiliaryPages.contains(newPage), profileIsAccessible(profile),
            let source = glances.openContext(for: id, page: page), source.independent, source.profile == profile,
            let workspace = snapshot, workspace.profiles.contains(where: { $0.id == profile }),
            case .create(let record) = workspace.auxiliaryOpen(
                nil, profileID: profile, quickView: false, isPrivate: false, onboarding: false, webLink: false,
                existingGlances: []), record.profileID == profile,
            glances.register(
                record.id, in: source.window, profile: profile, page: newPage, independent: true, record: record)
        else { return nil }
        auxiliaryPages.insert(newPage)
        return record.id
    }

    func glanceNavigationContext(_ id: UUID, page: UUID) -> (Workspace, AvenProfile)? {
        guard let glance = glances.openContext(for: id, page: page), profileIsAccessible(glance.profile),
            let snapshot = glance.independent ? self.snapshot : commandSnapshot(in: glance.window),
            let profile = snapshot.profiles.first(where: { $0.id == glance.profile })
        else { return nil }
        return (snapshot, profile)
    }

    var canChangeAuxiliarySession: Bool { !visiting }

    func promoteGlance(
        _ id: UUID, page: UUID, profile: UUID, from source: OpaquePointer?, to space: UUID, preparedURL: String?,
        workspaceRevision: inout UInt64, rowsRevision: inout UInt64, navigationRevision: inout UInt64
    ) throws -> String {
        let child = source.flatMap(regularWindow(for:))
        guard !visiting, source == nil || child != nil,
            let glance = glances.openContext(for: id, page: page), glance.profile == profile,
            (glance.independent || glance.window == (child?.id ?? session.primaryWindowID)),
            let navigation = glance.navigation, let revisions = commandRevisions(in: child?.id),
            let context = glanceNavigationContext(id, page: page), context.1.id == profile,
            !hasPresentedQuickView(in: child?.id),
            !tabCloses.values.contains(where: { $0.window == (child?.id ?? session.primaryWindowID) }),
            var snapshot = session.snapshot(in: child?.id ?? session.primaryWindowID),
            preparedURL == nil
                || (workspaceRevision == revision && rowsRevision == revisions.rows
                    && navigationRevision == glance.navigationRevision && preparedURL == navigation.url.absoluteString)
        else { throw WorkspaceStatus.invalid }
        func apply(to workspace: inout Workspace) throws {
            guard spaceIsAccessible(space),
                let target = workspace.auxiliaryDestinationProfile(
                    for: navigation.url, inSpace: space, isPrivate: false),
                case .adopt = AuxiliaryBrowsing.promotion(
                    sourceProfile: profile, destinationProfile: target,
                    isQuickView: glance.kind.isQuickView, isMaximized: true)
            else { throw WorkspaceStatus.unsupported }
            let now = Date()
            guard
                workspace.adoptAuxiliaryTab(
                    id, url: navigation.url, title: navigation.title, profile: profile, inSpace: space,
                    isPrivate: false, visitedAt: now), workspace.selectTab(id, visitedAt: now)
            else { throw WorkspaceStatus.invalid }
        }
        if preparedURL == nil {
            try apply(to: &snapshot)
            workspaceRevision = revision
            rowsRevision = revisions.rows
            navigationRevision = glance.navigationRevision
            return navigation.url.absoluteString
        }
        try mutate(in: child?.id ?? session.primaryWindowID) { try apply(to: &$0) }
        _ = glances.discard(id, page: page)
        return id.uuidString
    }

    func openPrivateWindow(from source: DesktopRegularWindow?) throws -> DesktopPrivateWindow {
        guard !visiting, source == nil || source?.owner === self,
            let starting = commandSnapshot(in: source?.id)
        else { throw WorkspaceStatus.invalid }
        guard privateWindow == nil else { throw WorkspaceStatus.busy }
        let window = try DesktopPrivateWindow(owner: self, source: starting)
        privateWindow = window
        return window
    }

    func transferWindowTab(
        from source: DesktopRegularWindow?, to target: DesktopRegularWindow?,
        tab: UUID, before: UUID?, commit: Bool
    ) throws {
        guard !visiting, source == nil || source?.owner === self,
            target == nil || target?.owner === self, source?.id != target?.id,
            let original = commandSnapshot(in: source?.id),
            let destination = commandSnapshot(in: target?.id),
            let location = original.tabLocation(tab),
            original.spaces[location.space].id == original.selectedSpaceID,
            let targetIndex = destination.spaceIndex(destination.selectedSpaceID),
            let route = closeRoute(for: tab, in: original), !hasCloseConflict(tab, route: route)
        else { throw WorkspaceStatus.invalid }
        let sourceSpace = original.spaces[location.space]
        let targetSpace = destination.spaces[targetIndex]
        let moving = sourceSpace.tabs[location.tab]
        guard !moving.pinned, !moving.isEssential, moving.folderID == nil,
            sourceSpace.split(containing: tab) == nil,
            sourceSpace.id == targetSpace.id || (sourceSpace.protection == nil && targetSpace.protection == nil),
            before == nil || targetSpace.tabs.contains(where: { $0.id == before && !$0.pinned })
        else { throw WorkspaceStatus.unsupported }
        func transfer(_ workspace: inout Workspace) throws {
            guard let current = workspace.tabLocation(tab),
                workspace.spaces[current.space].tabs[current.tab] == moving
            else { throw WorkspaceStatus.invalid }
            // A window move retains the live page's profile even across Spaces.
            workspace.spaces[current.space].tabs[current.tab].profileID = route.profile
            let request = TabTransfer(
                tabID: tab, destinationID: targetSpace.id,
                placement: .tabs, before: before, activate: true)
            guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true),
                !plan.replacesIdentity,
                let updated = plan.applying(to: workspace, replacementID: tab, hasLivePage: true)
            else { throw WorkspaceStatus.unsupported }
            workspace = updated
        }
        if commit {
            try mutate(in: target?.id ?? session.primaryWindowID, deselectOutside: [tab], transfer)
        } else {
            var preview = destination
            try transfer(&preview)
        }
    }

    func openRegularWindow(from source: DesktopRegularWindow?) -> DesktopRegularWindow? {
        guard !visiting, source == nil || source?.owner === self,
            let starting = session.snapshot(in: source?.id ?? session.primaryWindowID)
        else { return nil }
        let id = session.openWindow(selection: starting, keepSelection: false)
        let window = DesktopRegularWindow(owner: self, id: id)
        childRevisions[id] = Revisions(window: window)
        return window
    }

    func regularWindowSnapshot(_ id: UUID) -> Workspace? { commandSnapshot(in: id) }

    private var activeRegularWindows: [DesktopRegularWindow] {
        childRevisions.compactMap { id, state in
            guard let window = state.window, window.owner === self, session.snapshot(in: id) != nil else {
                return nil
            }
            return window
        }
    }

    var regularWindowCount: Int { activeRegularWindows.count }

    func regularWindow(for handle: OpaquePointer) -> DesktopRegularWindow? {
        activeRegularWindows.first { OpaquePointer(Unmanaged.passUnretained($0).toOpaque()) == handle }
    }

    func regularWindowPageHost(
        tab: UUID, windows: [DesktopRegularWindow], visible: [Bool], focused: Int?
    ) throws -> Int? {
        let active = activeRegularWindows
        guard !visiting, windows.count == active.count, Set(windows.map(\.id)) == Set(active.map(\.id)),
            visible.count == windows.count + 1,
            focused.map { visible.indices.contains($0) } ?? true
        else { throw WorkspaceStatus.invalid }
        let snapshots = [snapshot] + windows.map { commandSnapshot(in: $0.id) }
        guard snapshots.allSatisfy({ $0 != nil }) else { throw WorkspaceStatus.invalid }
        let eligible = snapshots.enumerated().map { index, workspace in
            guard visible[index], let workspace, let space = workspace.spaceIndex(workspace.selectedSpaceID) else {
                return false
            }
            return WindowPageVisibility(
                tabs: workspace.spaces[space].visibleTabIDs, preview: nil, reader: nil, browsing: true
            ).displays(tab)
        }
        let focusedDisplaysPage = focused.map { eligible[$0] } ?? false
        return WindowPageRouting.displayHost(
            focused: focused, focusedDisplaysPage: focusedDisplaysPage,
            visibleHosts: eligible.indices.filter { eligible[$0] })
    }

    func restoreRegularWindow(_ restorationID: UUID) throws -> DesktopRegularWindow {
        guard !visiting, let workspace = snapshot else { throw WorkspaceStatus.invalid }
        guard workspace.preferences?.restoreSession != false else { throw WorkspaceStatus.unsupported }
        guard let record = restorableRegularWindowStates(workspace).first(where: { $0.id == restorationID }),
            !activeRegularWindows.contains(where: { $0.restorationID == restorationID })
        else { throw WorkspaceStatus.invalid }
        let id = session.openWindow(restoring: record)
        let window = DesktopRegularWindow(owner: self, id: id, restorationID: restorationID)
        childRevisions[id] = Revisions(window: window)
        return window
    }

    // The application coordinator has consent from every owner before this
    // single atomic save. No page/window/Core close operation belongs here.
    func commitApplicationQuit(_ batch: ApplicationQuitBatch) throws {
        let children = activeRegularWindows
        guard !visiting, batch.stamps.count == children.count + 1,
            batch.stamps.count <= 128, batch.drafts.count <= 128,
            Set(batch.stamps.map(\.window)).count == batch.stamps.count,
            Set(batch.stamps.map(\.window)) == Set([""] + children.map { $0.id.uuidString }),
            batch.stamps.allSatisfy({ stamp in
                let id = stamp.window.isEmpty ? nil : UUID(uuidString: stamp.window)
                return (stamp.window.isEmpty || id != nil) && applicationQuitStamp(in: id) == stamp
            }), Set(batch.drafts.map { $0.base.id }).count == batch.drafts.count,
            Set(batch.retiredWindows).count == batch.retiredWindows.count,
            Set(batch.windows.map(\.id)).isDisjoint(with: Set(batch.retiredWindows)),
            batch.windows.count + batch.retiredWindows.count == children.count,
            Set(batch.windows.map(\.id) + batch.retiredWindows) == Set(children.map(\.id)),
            Set(batch.windows.map(\.id)).count == batch.windows.count,
            batch.saveLayout || (batch.windows.isEmpty && batch.primaryFrame == nil && !batch.primaryHidden),
            !batch.saveLayout || ((!batch.primaryHidden || !batch.windows.isEmpty)
                && (batch.primaryFrame == nil || batch.primaryFrame?.isUsableDesktopPlacement == true))
        else { throw WorkspaceStatus.invalid }
        var records: [RegularWindowState] = []
        if batch.saveLayout {
            for record in batch.windows {
                guard let child = children.first(where: { $0.id == record.id }),
                    record.placement == nil || record.placement?.isUsableDesktopPlacement == true,
                    let snapshot = rawCommandSnapshot(in: child.id)
                else { throw WorkspaceStatus.invalid }
                records.append(RegularWindowState(id: child.restorationID, placement: record.placement, workspace: snapshot))
            }
        }
        try mutate { workspace in
            // A nested writer can never publish a stale preparation.
            guard batch.stamps.allSatisfy({ stamp in
                applicationQuitStamp(in: stamp.window.isEmpty ? nil : UUID(uuidString: stamp.window)) == stamp
            }) else { throw WorkspaceStatus.invalid }
            for draft in batch.drafts {
                guard draft.base.id == draft.value.id, spaceIsAccessible(draft.base.id),
                    let space = workspace.spaces.first(where: { $0.id == draft.base.id }),
                    draft.base.matchesSaved(space)
                else { throw WorkspaceStatus.invalid }
                try draft.value.apply(to: &workspace, fallback: space.name)
            }
            if let ask = batch.askAgain {
                var preferences = workspace.preferences ?? BrowserPreferences()
                preferences.warnBeforeQuitting = ask
                workspace.preferences = preferences
            }
            if batch.saveLayout && workspace.preferences?.restoreSession != false {
                workspace.regularWindowStates = records.isEmpty ? nil : records
                workspace.primaryWindowPlacement = batch.primaryFrame
                workspace.primaryWindowHidden = batch.primaryHidden ? true : nil
            }
        }
    }

    func saveRegularWindowLayout(
        _ windows: [(DesktopRegularWindow, WindowPlacement?)], primaryFrame: WindowPlacement?, primaryHidden: Bool
    ) throws {
        guard !visiting, windows.count == activeRegularWindows.count, var workspace = rawSnapshot,
            !primaryHidden || !windows.isEmpty,
            primaryFrame == nil || primaryFrame?.isUsableDesktopPlacement == true,
            Set(windows.map { $0.0.id }) == Set(activeRegularWindows.map(\.id)),
            Set(windows.map { $0.0.restorationID }).count == windows.count
        else { throw WorkspaceStatus.invalid }
        guard workspace.preferences?.restoreSession != false else { throw WorkspaceStatus.unsupported }
        var records: [RegularWindowState] = []
        for (window, placement) in windows {
            guard window.owner === self, childRevisions[window.id]?.window === window,
                placement == nil || placement?.isUsableDesktopPlacement == true,
                let selection = session.snapshot(in: window.id)
            else { throw WorkspaceStatus.invalid }
            records.append(RegularWindowState(id: window.restorationID, placement: placement, workspace: selection))
        }
        let previous = workspace
        workspace.regularWindowStates = records.isEmpty ? nil : records
        workspace.primaryWindowPlacement = primaryFrame
        workspace.primaryWindowHidden = primaryHidden ? true : nil
        guard workspace != previous else { return }
        // Publish only after the same atomic Workspace save accepts the entire layout.
        guard
            try session.updateWorkspace(
                workspace, in: session.primaryWindowID,
                refreshingSavedWindows: Dictionary(
                    uniqueKeysWithValues: activeRegularWindows.map { ($0.restorationID, $0.id) }), persist: file.save)
        else { throw WorkspaceStatus.invalid }
    }

    func closeRegularWindow(_ id: UUID) {
        if spaceAuthentication?.window == id {
            spaceAuthentication = nil
            #if os(Windows)
                file.encryptedStorage?.removal = nil
            #endif
        }
        for tab in tabCloses.keys.filter({ tabCloses[$0]?.window == id }) {
            guard let pending = tabCloses.removeValue(forKey: tab) else { continue }
            _ = session.finishUnload(pending.token, forTab: tab, allowed: false, samePage: true)
        }
        quickViews = quickViews.filter { $0.value.window != id }
        spaceProfilePlans.removeValue(forKey: id)
        childRevisions.removeValue(forKey: id)
        deviceCaptures.retire(id)
        session.closeWindow(id)
    }

    func canClearTab(
        in child: UUID?, expectedSpace: UUID, tab: UUID, sourceProfile: UUID, mediaFlags: UInt32,
        manager: Bool = false
    ) throws -> Bool {
        guard !visiting, mediaFlags & ~UInt32(7) == 0,
            let workspace = commandSnapshot(in: child),
            manager || workspace.selectedSpaceID == expectedSpace, let position = workspace.tabLocation(tab),
            workspace.spaces[position.space].id == expectedSpace,
            let route = closeRoute(for: tab, in: workspace), route.profile == sourceProfile,
            workspace.profiles.contains(where: { $0.id == sourceProfile })
        else { throw WorkspaceStatus.invalid }
        guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
        return workspace.spaces[position.space].tabs[position.tab].canClear(
            audible: mediaFlags & 1 != 0, meeting: mediaFlags & 2 != 0, pictureInPicture: mediaFlags & 4 != 0)
    }

    func beginTabClose(in window: UUID?, tab: UUID, page: UUID) throws -> UUID {
        try beginRegularTabClose(in: window ?? session.primaryWindowID, tab: tab, page: page)
    }

    func finishTabClose(in window: UUID?, tab: UUID, page: UUID, token: UUID, allowed: Bool) throws {
        try finishRegularTabClose(
            in: window ?? session.primaryWindowID, tab: tab, page: page, token: token, allowed: allowed)
    }

    func beginRegularTabClose(in window: UUID, tab: UUID, page: UUID) throws -> UUID {
        guard !visiting, let workspace = commandSnapshot(in: window), let route = closeRoute(for: tab, in: workspace),
            let position = workspace.tabLocation(tab),
            workspace.spaces[position.space].tabs[position.tab].folioID == nil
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
        guard approved, !pending.routeChanged, let workspace = commandSnapshot(in: window),
            closeRoute(for: tab, in: workspace) == pending.route
        else { throw WorkspaceStatus.invalid }
        try closeRegularTab(in: window, tab: tab, removePin: false)
    }

    func closeRegularTab(in window: UUID, tab: UUID, removePin: Bool, closingFolio: UUID? = nil) throws {
        guard let workspace = commandSnapshot(in: window), let location = workspace.tabLocation(tab),
            let route = closeRoute(for: tab, in: workspace)
        else {
            throw WorkspaceStatus.invalid
        }
        guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
        let source = workspace.spaces[location.space].tabs[location.tab]
        guard !removePin || source.pinned else { throw WorkspaceStatus.invalid }
        guard source.folioID == closingFolio else { throw WorkspaceStatus.unsupported }
        try mutate(
            in: window, deselectOutside: source.pinned && !removePin ? [tab] : [], closingFolio: closingFolio
        ) { workspace in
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

    fileprivate func reorderOrdinaryTab(
        _ tab: UUID, beside anchor: UUID, after: Bool, in spaceID: UUID, sourceWindow: UUID? = nil
    ) throws {
        try mutate(in: sourceWindow ?? session.primaryWindowID) { workspace in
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

    private enum SidebarPlacement: Int32 {
        case before = 4, after, folderFirst, groupWithPin, beforeFolder, afterFolder
    }

    private func placeSidebarTab(
        _ tab: UUID, beside anchor: UUID, operation: SidebarPlacement,
        in spaceID: UUID, sourceWindow: UUID?, commit: Bool
    ) throws {
        func placed(_ workspace: Workspace) throws -> Workspace {
            guard spaceID == workspace.selectedSpaceID, let index = workspace.spaceIndex(spaceID),
                let source = closeRoute(for: tab, in: workspace), source.space == spaceID,
                source.split == nil, workspace.profiles.contains(where: { $0.id == source.profile }),
                let position = workspace.tabLocation(tab)
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: source) else { throw WorkspaceStatus.busy }
            let original = workspace.spaces[position.space].tabs[position.tab]
            guard original.pendingWebNavigation != true else { throw WorkspaceStatus.invalid }
            let space = workspace.spaces[index]
            let placement: TabPlacement
            var before: UUID?
            var beforeFolder: UUID?
            let after = operation == .after || operation == .afterFolder
            var siblingAnchor: AvenSpace.PinnedItem?
            if operation == .beforeFolder || operation == .afterFolder {
                guard !space.pinsCollapsed, let folder = space.folders.first(where: { $0.id == anchor }) else {
                    throw WorkspaceStatus.invalid
                }
                placement = folder.parentID.map(TabPlacement.folder) ?? .pins
                siblingAnchor = .folder(anchor)
            } else if operation == .folderFirst {
                guard space.folders.contains(where: { $0.id == anchor }) else { throw WorkspaceStatus.invalid }
                placement = .folder(anchor)
            } else {
                guard let target = closeRoute(for: anchor, in: workspace), target.space == spaceID,
                    target.split == nil || space.split(containing: anchor)?.anchor == anchor,
                    workspace.profiles.contains(where: { $0.id == target.profile }),
                    let destination = workspace.tabLocation(anchor)
                else { throw WorkspaceStatus.invalid }
                guard !hasCloseConflict(anchor, route: target) else { throw WorkspaceStatus.busy }
                let other = workspace.spaces[destination.space].tabs[destination.tab]
                guard other.pendingWebNavigation != true else { throw WorkspaceStatus.invalid }
                if operation == .groupWithPin {
                    guard !space.pinsCollapsed else { throw WorkspaceStatus.invalid }
                    let group = try stagePinGroup(
                        in: workspace, source: spaceID, destination: spaceID, moving: tab, anchor: anchor,
                        name: "New Folder")
                    let move = TabTransfer(
                        tabID: tab, destinationID: spaceID, placement: .folder(group.folder), before: nil,
                        activate: false)
                    guard case .ready(let plan) = move.decide(in: group.workspace, isPrivate: false, hasLivePage: true),
                        let result = plan.applying(to: group.workspace, replacementID: tab, hasLivePage: true)
                    else { throw WorkspaceStatus.invalid }
                    return result
                }
                placement =
                    space.split(containing: anchor) != nil
                    ? .tabs : other.isEssential ? .essentials : space.dropPlacement(for: other)
                if tab == anchor { return workspace }
                if placement == .pins || other.folderID != nil && space.split(containing: anchor) == nil {
                    siblingAnchor = .tab(anchor)
                } else {
                    let siblings = space.dropMembers(in: placement, excluding: tab)
                    guard let neighbor = siblings.firstIndex(where: { $0.id == anchor }) else {
                        throw WorkspaceStatus.invalid
                    }
                    before = after ? siblings.dropFirst(neighbor + 1).first?.id : anchor
                }
            }
            // Local and internal pages can only move among ordinary tabs.
            guard placement == .tabs || isDesktopPage(original.url) else { throw WorkspaceStatus.unsupported }
            let sourcePlacement: TabPlacement = original.isEssential ? .essentials : space.dropPlacement(for: original)
            let samePlacement = sourcePlacement == placement
            if siblingAnchor != nil || operation == .folderFirst {
                let items: [AvenSpace.PinnedItem]
                if case .folder(let parent) = placement {
                    items = FolderTree(space).children[parent] ?? []
                } else {
                    items = space.pinnedItems
                }
                let remaining = items.filter { $0 != .tab(tab) }
                let next: AvenSpace.PinnedItem?
                if let siblingAnchor {
                    guard let index = remaining.firstIndex(of: siblingAnchor) else { throw WorkspaceStatus.invalid }
                    next = remaining.dropFirst(index + (after ? 1 : 0)).first
                } else {
                    next = remaining.first
                }
                if samePlacement, let current = items.firstIndex(of: .tab(tab)),
                    items.dropFirst(current + 1).first == next
                {
                    return workspace
                }
                switch next {
                case .tab(let id): before = id
                case .folder(let id): beforeFolder = id
                case nil: break
                }
            } else if samePlacement {
                let members = (placement == .tabs ? space.sidebarTabRows : space.standaloneTabs).filter {
                    ($0.isEssential && space.split(containing: $0.id) == nil
                        ? TabPlacement.essentials : space.dropPlacement(for: $0)) == placement
                }
                guard let current = members.firstIndex(where: { $0.id == tab }) else { throw WorkspaceStatus.invalid }
                if members.dropFirst(current + 1).first?.id == before { return workspace }
            }
            let request = TabTransfer(
                tabID: tab, destinationID: spaceID, placement: placement, before: before, activate: false,
                beforeFolder: beforeFolder)
            switch request.decide(in: workspace, isPrivate: false, hasLivePage: true) {
            case .ready(let plan):
                guard !plan.replacesIdentity,
                    var updated = plan.applying(to: workspace, replacementID: tab, hasLivePage: true),
                    let moved = updated.tabLocation(tab)
                else { throw WorkspaceStatus.unsupported }
                // Reordering within a section preserves its complete saved metadata.
                if samePlacement { updated.spaces[moved.space].tabs[moved.tab] = original }
                return updated
            case .unchanged: return workspace
            case .rejected(.unavailable): throw WorkspaceStatus.invalid
            case .rejected(.essentialsFull), .needsUnload: throw WorkspaceStatus.unsupported
            }
        }
        if commit {
            try mutate(in: sourceWindow ?? session.primaryWindowID) { workspace in workspace = try placed(workspace) }
        } else {
            guard !visiting, let workspace = commandSnapshot(in: sourceWindow) else { throw WorkspaceStatus.invalid }
            _ = try placed(workspace)
        }
    }

    func regularSidebarAction(
        in window: UUID?, expectedSpace: UUID, kind: Int32, item: UUID?, anchor: UUID?
    ) throws {
        guard let starting = commandSnapshot(in: window), starting.selectedSpaceID == expectedSpace,
            let index = starting.spaceIndex(expectedSpace)
        else { throw WorkspaceStatus.invalid }
        switch kind {
        case 0:
            guard item == nil, anchor == nil else { throw WorkspaceStatus.invalid }
        case 1:
            guard let item, anchor == nil, starting.spaces[index].folders.contains(where: { $0.id == item })
            else { throw WorkspaceStatus.invalid }
        case 2, 3:
            guard let item, let anchor else { throw WorkspaceStatus.invalid }
            try reorderOrdinaryTab(item, beside: anchor, after: kind == 3, in: expectedSpace, sourceWindow: window)
            return
        case 4...9, 260...265:
            guard let item, let anchor else { throw WorkspaceStatus.invalid }
            guard let operation = SidebarPlacement(rawValue: kind & 255) else { throw WorkspaceStatus.invalid }
            try placeSidebarTab(
                item, beside: anchor, operation: operation,
                in: expectedSpace, sourceWindow: window, commit: kind < 256)
            return
        default: throw WorkspaceStatus.invalid
        }
        _ = try mutate(in: window ?? session.primaryWindowID) { workspace in
            guard workspace.selectedSpaceID == expectedSpace else { throw WorkspaceStatus.invalid }
            return try apply(
                kind == 0 ? .togglePins : .toggleFolder, id: item?.uuidString ?? "", value: "", argument: "",
                workspace: &workspace)
        }
    }

    func duplicateTab(
        in window: UUID?, expectedSpace: UUID, tab: UUID, expectedURL: String?, expectedProfile: UUID?, commit: Bool
    ) throws -> (value: String, profile: UUID) {
        func source(_ workspace: Workspace) throws -> (AvenTab, UUID) {
            guard workspace.selectedSpaceID == expectedSpace, let location = workspace.tabLocation(tab),
                workspace.spaces[location.space].id == expectedSpace,
                let route = closeRoute(for: tab, in: workspace)
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
            let original = workspace.spaces[location.space].tabs[location.tab]
            let profile =
                workspace.websiteProfile(for: original.url, isPrivate: false)
                ?? original.profileID ?? workspace.spaces[location.space].profileID
            guard isDesktopPage(original.url), workspace.profiles.contains(where: { $0.id == profile })
            else { throw WorkspaceStatus.unsupported }
            return (original, profile)
        }
        guard let snapshot = commandSnapshot(in: window) else { throw WorkspaceStatus.invalid }
        let (original, profile) = try source(snapshot)
        guard commit else { return (original.url.absoluteString, profile) }
        guard expectedURL == original.url.absoluteString, expectedProfile == profile else {
            throw WorkspaceStatus.invalid
        }
        return try mutate(in: window ?? session.primaryWindowID) { workspace in
            let (current, currentProfile) = try source(workspace)
            guard current.url == original.url, currentProfile == profile,
                let copy = workspace.duplicateTab(
                    tab, websiteProfile: workspace.websiteProfile(for: current.url, isPrivate: false)),
                workspace.selectTab(copy, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
            return (copy.uuidString, profile)
        }
    }

    func visitPlacementFolders(
        in child: UUID?, expectedSpace: UUID, context: UnsafeMutableRawPointer?, visitor: WorkspaceVisitor
    ) throws {
        guard !visiting else { throw WorkspaceStatus.busy }
        guard let workspace = commandSnapshot(in: child), workspace.selectedSpaceID == expectedSpace,
            let space = workspace.spaces.first(where: { $0.id == expectedSpace })
        else { throw WorkspaceStatus.invalid }
        visiting = true
        defer { visiting = false }
        let paths = FolderTree(pathsIn: space)
        for folder in space.folders where folder.live == nil {
            let title = paths.label(folder.id)
            Row(kind: .folder, id: folder.id.uuidString, containerID: space.id.uuidString, title: title)
                .visit(visitor, context: context)
        }
    }

    func visitFolder(
        in child: UUID?, expectedSpace: UUID, expectedProfile: UUID, folder id: UUID,
        context: UnsafeMutableRawPointer?, visitor: FolderVisitor, manager: Bool = false
    ) throws -> (workspace: UInt64, rows: UInt64) {
        guard !visiting else { throw WorkspaceStatus.busy }
        guard let revisions = commandRevisions(in: child), let workspace = commandSnapshot(in: child),
            manager || workspace.selectedSpaceID == expectedSpace,
            let space = workspace.spaces.first(where: { $0.id == expectedSpace }), space.profileID == expectedProfile,
            workspace.profiles.contains(where: { $0.id == expectedProfile }),
            let folder = space.folders.first(where: { $0.id == id })
        else { throw WorkspaceStatus.invalid }
        var members: [(tab: AvenTab, profile: UUID, visited: TimeInterval?)] = []
        let projection = SidebarRows(space: space, manager: true)
        let paths = FolderTree(pathsIn: space)
        for tab in projection.folderTabs[id] ?? [] {
            guard let profile = workspace.profile(forTab: tab.id),
                workspace.profiles.contains(where: { $0.id == profile }),
                tab.lastVisitedAt?.timeIntervalSince1970.isFinite != false
            else { throw WorkspaceStatus.invalid }
            members.append((tab, profile, tab.lastVisitedAt?.timeIntervalSince1970))
        }
        let snapshotRevision = (workspace: revision, rows: revisions.rows)
        visiting = true
        defer { visiting = false }
        Row(
            kind: .folder, id: id.uuidString, containerID: space.id.uuidString,
            profileID: space.profileID.uuidString, title: folder.name, icon: folder.icon,
            flags: folder.desktopFolderFlags
                | (paths.path(to: id)?.contains(where: \.collapsed) == true ? Flag.collapsed : 0)
        ).visitFolder(visitor, context: context)
        for (tab, profile, visited) in members {
            let title = tab.desktopFolderTitle(in: id, paths: paths)
            Row(
                kind: .folderTab, id: tab.id.uuidString, containerID: id.uuidString, profileID: profile.uuidString,
                title: title, url: tab.url.absoluteString, icon: tab.icon ?? "",
                flags: (tab.id == space.selectedTabID ? Flag.selected : 0) | (tab.pinned ? Flag.pinned : 0)
                    | (isDesktopPage(tab.url) ? 0 : Flag.unsupportedNavigation)
                    | (tab.pendingWebNavigation == true ? Flag.pendingWebNavigation : 0)
            ).visitFolder(visitor, context: context, visited: visited)
        }
        return snapshotRevision
    }

    func editFolder(
        in child: UUID?, expectedSpace: UUID, expectedProfile: UUID, folder: UUID,
        expectedRevision: UInt64, expectedRowsRevision: UInt64, operation: Int32, value: String
    ) throws {
        guard !visiting else { throw WorkspaceStatus.busy }
        guard revision == expectedRevision, commandRevisions(in: child)?.rows == expectedRowsRevision
        else { throw WorkspaceStatus.invalid }
        try mutate(in: child ?? session.primaryWindowID) { workspace in
            guard self.revision == expectedRevision, self.commandRevisions(in: child)?.rows == expectedRowsRevision,
                workspace.selectedSpaceID == expectedSpace,
                let space = workspace.spaces.first(where: { $0.id == expectedSpace }),
                space.profileID == expectedProfile, workspace.profiles.contains(where: { $0.id == expectedProfile }),
                space.folders.contains(where: { $0.id == folder })
            else { throw WorkspaceStatus.invalid }
            let changed: Bool
            switch operation {
            case 0: changed = workspace.renameFolder(folder, name: value, inSpace: expectedSpace)
            case 1: changed = workspace.setFolderIcon(folder, icon: value, inSpace: expectedSpace)
            case 2:
                guard value.isEmpty else { throw WorkspaceStatus.invalid }
                changed = workspace.removeFolder(folder, inSpace: expectedSpace)
            default: throw WorkspaceStatus.invalid
            }
            guard changed else { throw WorkspaceStatus.invalid }
        }
    }

    func placeRegularTab(
        in child: UUID?, expectedSpace: UUID, tab: UUID, sourceProfile: UUID,
        action: Int32, folder: String, commit: Bool
    ) throws {
        let window = child ?? session.primaryWindowID
        func transfer(in workspace: Workspace) throws -> TabTransfer.Decision {
            guard workspace.selectedSpaceID == expectedSpace, let position = workspace.tabLocation(tab),
                workspace.spaces[position.space].id == expectedSpace,
                let route = closeRoute(for: tab, in: workspace), route.profile == sourceProfile,
                workspace.profiles.contains(where: { $0.id == sourceProfile }), route.split == nil
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
            let source = workspace.spaces[position.space].tabs[position.tab]
            let placement: TabPlacement
            let unchanged: Bool
            switch Action(rawValue: action) {
            case nil where action == 40 || action == 41:
                guard folder.isEmpty, source.pendingWebNavigation != true,
                    let move = workspace.spaces[position.space].pinIndentation(tab, indent: action == 40)
                else { throw WorkspaceStatus.invalid }
                placement = move.parent.map(TabPlacement.folder) ?? .pins
                unchanged = false
            case .pinTab:
                guard folder.isEmpty else { throw WorkspaceStatus.invalid }
                placement = .pins
                unchanged = source.pinned && !source.isEssential && source.folderID == nil
            case .makeEssential:
                guard folder.isEmpty else { throw WorkspaceStatus.invalid }
                placement = .essentials
                unchanged = source.isEssential
            case .unpinTab:
                guard folder.isEmpty else { throw WorkspaceStatus.invalid }
                placement = .tabs
                unchanged = !source.pinned && !source.isEssential && source.folderID == nil
            case .moveTabToFolder:
                guard let destination = UUID(uuidString: folder),
                    workspace.spaces[position.space].folders.contains(where: { $0.id == destination })
                else { throw WorkspaceStatus.invalid }
                placement = .folder(destination)
                unchanged = source.pinned && !source.isEssential && source.folderID == destination
            default: throw WorkspaceStatus.invalid
            }
            guard unchanged || placement == .tabs || isDesktopPage(source.url) else {
                throw WorkspaceStatus.unsupported
            }
            return TabTransfer(
                tabID: tab, destinationID: expectedSpace, placement: placement,
                before: unchanged ? tab : nil, activate: false
            ).decide(in: workspace, isPrivate: false, hasLivePage: true)
        }
        func placed(_ workspace: Workspace) throws -> Workspace {
            switch try transfer(in: workspace) {
            case .ready(let plan):
                guard !plan.replacesIdentity,
                    let updated = plan.applying(to: workspace, replacementID: tab, hasLivePage: true)
                else { throw WorkspaceStatus.unsupported }
                return updated
            case .unchanged: return workspace
            case .rejected(.unavailable): throw WorkspaceStatus.invalid
            case .rejected(.essentialsFull), .needsUnload: throw WorkspaceStatus.unsupported
            }
        }
        if commit {
            try mutate(in: window) { workspace in workspace = try placed(workspace) }
        } else {
            guard !visiting, let workspace = session.snapshot(in: window) else { throw WorkspaceStatus.invalid }
            _ = try placed(workspace)
        }
    }

    func toolbarNavigation(window: UUID, page: @escaping () -> DesktopPageNavigation.Page?) -> DesktopPageNavigation {
        DesktopPageNavigation(window: window, session: session, privateWindow: false, page: page)
    }

    func matchesOpener(for tab: UUID, opener: UUID, in window: UUID?) -> Bool {
        !visiting && session.opener(forTab: tab, in: window ?? session.primaryWindowID) == opener
    }

    func openBackgroundLink(
        in window: UUID?, expectedSpace: UUID, opener: UUID, sourceProfile: UUID, address: String
    ) throws -> UUID {
        let destination = try browserURL(address)
        let owner = window ?? session.primaryWindowID
        let child = try mutate(in: owner) { workspace in
            guard workspace.selectedSpaceID == expectedSpace, let index = workspace.spaceIndex(expectedSpace),
                workspace.spaces[index].visibleTabIDs.contains(opener),
                let route = closeRoute(for: opener, in: workspace), route.space == expectedSpace,
                route.profile == sourceProfile, workspace.profiles.contains(where: { $0.id == sourceProfile })
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(opener, route: route) else { throw WorkspaceStatus.busy }
            let tab = UUID()
            guard
                case .adopted(let space) = workspace.adoptRendererTab(
                    tab, opener: opener, profile: sourceProfile, url: destination, title: destination.host ?? "New Tab"),
                space == expectedSpace,
                let action = workspace.navigationAction(
                    tab: tab, to: destination, originatingProfile: sourceProfile, isPrivate: false)
            else { throw WorkspaceStatus.unsupported }
            switch action {
            case .replace(let binding):
                guard workspace.profiles.contains(where: { $0.id == binding }),
                    let replacement = workspace.replaceNavigationTab(
                        tab, url: destination, profile: binding, webLink: true, visitedAt: Date())
                else { throw WorkspaceStatus.unsupported }
                return replacement.id
            case .load:
                guard let page = workspace.createdPage(for: tab, isPrivate: false),
                    workspace.profiles.contains(where: { $0.id == page.profile })
                else { throw WorkspaceStatus.unsupported }
                workspace.acceptPageBinding(page)
                return tab
            }
        }
        session.recordOpener(forTab: child, opener: opener, in: owner)
        return child
    }

    func adoptRendererTab(
        in window: UUID?, expectedSpace: UUID, opener: UUID, sourceProfile: UUID,
        page: UUID, address: String, title: String, presentation: RendererTabPresentation
    ) throws -> UUID {
        let owner = window ?? session.primaryWindowID
        let child = try mutate(in: owner) { workspace in
            guard spaceIsAccessible(expectedSpace), profileIsAccessible(sourceProfile),
                let index = workspace.spaceIndex(expectedSpace),
                presentation == .pictureInPicture
                    || (workspace.selectedSpaceID == expectedSpace
                        && workspace.spaces[index].visibleTabIDs.contains(opener)),
                let route = closeRoute(for: opener, in: workspace), route.space == expectedSpace,
                route.profile == sourceProfile, workspace.profiles.contains(where: { $0.id == sourceProfile })
            else { throw WorkspaceStatus.invalid }
            let retaining = presentation == .pictureInPicture ? owner : nil
            guard !hasCloseConflict(opener, route: route, retainingPreviewIn: retaining) else {
                throw WorkspaceStatus.busy
            }
            guard
                case .adopted(let space) = workspace.adoptRendererTab(
                    page, opener: opener, profile: sourceProfile, url: URL(string: address), title: title),
                space == expectedSpace
            else { throw WorkspaceStatus.unsupported }
            // An opener may keep its profile despite a website rule. A separate
            // source tab has no such exemption. Check its actual binding before
            // selecting or saving the provisional tab.
            let prefix = "view-source:"
            if address.prefix(prefix.count).lowercased() == prefix {
                let inspected = try browserURL(String(address.dropFirst(prefix.count)))
                guard presentation == .foreground,
                    let candidate = workspace.spaces[index].tabs.first(where: { $0.id == page }),
                    candidate.url.absoluteString == address,
                    navigationProfile(in: workspace, url: inspected, contextProfile: sourceProfile, tab: page)
                        == .allowed
                else { throw WorkspaceStatus.unsupported }
            }
            if presentation.selectsTab {
                guard workspace.selectTab(page, visitedAt: Date()) else { throw WorkspaceStatus.invalid }
            }
            return page
        }
        session.recordOpener(forTab: child, opener: opener, in: owner)
        return child
    }

    func replaceRendererTabForProfile(
        in window: UUID?, tab: UUID, owningSpace: UUID, sourceProfile: UUID,
        sourceAddress: String, destination: String, expectedTarget: UUID? = nil
    ) throws -> UUID {
        let targetURL = try browserURL(destination)
        return try mutate(
            in: window ?? session.primaryWindowID, replacingOutside: { (tab, $0) }
        ) { workspace in
            guard let route = closeRoute(for: tab, in: workspace), route.space == owningSpace,
                route.profile == sourceProfile, route.url.absoluteString == sourceAddress,
                workspace.profiles.contains(where: { $0.id == sourceProfile })
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
            guard
                case .replace(let target) = workspace.navigationAction(
                    tab: tab, to: targetURL, originatingProfile: sourceProfile, isPrivate: false),
                expectedTarget == nil || expectedTarget == target,
                workspace.profiles.contains(where: { $0.id == target }),
                let replacement = workspace.replaceNavigationTab(
                    tab, url: targetURL, profile: target, webLink: true, visitedAt: Date())
            else { throw WorkspaceStatus.unsupported }
            workspace.regularWindowStates = workspace.regularWindowStates?.map {
                $0.replacingSelection(tab, with: replacement.id)
            }
            return replacement.id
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

    private func hasCloseConflict(_ id: UUID, route: CloseRoute, retainingPreviewIn window: UUID? = nil) -> Bool {
        let previewConflict = quickViews.values.contains {
            $0.source == id && ($0.window != window || $0.closeRequest != nil || !profileIsAccessible($0.profile))
        }
        return previewConflict || tabCloses[id] != nil
            || route.split?.tabIDs.contains(where: { tabCloses[$0] != nil }) == true
    }

    func canManageTab(_ tab: UUID, in space: UUID, workspace: Workspace) -> Bool {
        guard let route = closeRoute(for: tab, in: workspace), route.space == space,
            !hasCloseConflict(tab, route: route), profileIsAccessible(route.profile)
        else { return false }
        return true
    }

    func validateSplitMembers(_ ids: [UUID], in workspace: Workspace, space: Int) throws {
        guard !ids.isEmpty else { throw WorkspaceStatus.invalid }
        for id in ids {
            guard let route = closeRoute(for: id, in: workspace), route.space == workspace.spaces[space].id,
                let tab = workspace.spaces[space].tabs.first(where: { $0.id == id }),
                tab.pendingWebNavigation != true, workspace.profiles.contains(where: { $0.id == route.profile }),
                workspace.permitsDesktopSplitPane(tab, in: workspace.spaces[space])
            else { throw WorkspaceStatus.unsupported }
            guard !hasCloseConflict(id, route: route) else { throw WorkspaceStatus.busy }
        }
    }

    func hasPresentedQuickView(in window: UUID?) -> Bool {
        guard let workspace = commandSnapshot(in: window),
            let index = workspace.spaceIndex(workspace.selectedSpaceID),
            let selected = workspace.spaces[index].selectedTabID
        else { return false }
        return quickViews.values.contains {
            $0.window == (window ?? session.primaryWindowID) && $0.source == selected
                && profileIsAccessible($0.profile)
        }
    }

    func validateSplitCommand(in child: UUID?, space: UUID, selected: UUID, split: AvenSplit?) throws {
        guard try splitCommandAvailability(in: child, space: space, selected: selected, split: split) == .ready
        else { throw WorkspaceStatus.invalid }
    }

    enum SplitAvailability: String, Encodable { case ready, noPage, full }

    func splitCommandAvailability(
        in child: UUID?, space: UUID, selected: UUID?, split: AvenSplit?
    ) throws -> SplitAvailability {
        guard !visiting, !hasPresentedQuickView(in: child),
            let snapshot = commandSnapshot(in: child), snapshot.selectedSpaceID == space,
            let index = snapshot.spaceIndex(space), snapshot.spaces[index].selectedTabID == selected,
            snapshot.spaces[index].activeSplit == split
        else { throw WorkspaceStatus.invalid }
        guard selected != nil else { return .noPage }
        let members = snapshot.spaces[index].visibleTabIDs
        guard members.count < SplitLayout.limit else { return .full }
        try validateSplitMembers(members, in: snapshot, space: index)
        return .ready
    }

    func splitRegularWindow(
        in child: UUID?, expectedSpace: UUID, selected: UUID?, target: UUID, operation: DesktopSplitOperation,
        layout: String, workspaceRevision: inout UInt64, rowsRevision: inout UInt64, commit: Bool
    ) throws -> UUID? {
        guard !visiting, let revisions = commandRevisions(in: child),
            !commit || (workspaceRevision == revision && rowsRevision == revisions.rows),
            !hasPresentedQuickView(in: child), var snapshot = commandSnapshot(in: child)
        else { throw WorkspaceStatus.invalid }
        func apply(to workspace: inout Workspace) throws -> UUID? {
            guard workspace.selectedSpaceID == expectedSpace, let index = workspace.spaceIndex(expectedSpace),
                workspace.spaces[index].selectedTabID == selected,
                operation == .open || operation == .closeGroup || selected != nil
            else { throw WorkspaceStatus.invalid }
            let space = workspace.spaces[index]
            let ids: [UUID]
            switch operation {
            case .open:
                guard space.tabs.contains(where: { $0.id == target }) else { throw WorkspaceStatus.invalid }
                ids = Array(Set(space.visibleTabIDs + (space.split(containing: target)?.tabIDs ?? [target])))
            case .detach:
                guard let group = space.split(containing: target) else { throw WorkspaceStatus.invalid }
                ids = group.tabIDs
            default:
                guard let group = space.splits.first(where: { $0.id == target }) else { throw WorkspaceStatus.invalid }
                ids = group.tabIDs
            }
            try validateSplitMembers(ids, in: workspace, space: index)
            return try workspace.applyScopedDesktopSplit(operation, target: target, layout: layout, in: index)
        }
        if !commit {
            _ = try apply(to: &snapshot)
            workspaceRevision = revision
            rowsRevision = revisions.rows
            return nil
        }
        return try mutate(in: child ?? session.primaryWindowID) { try apply(to: &$0) }
    }

    func dropRegularWindowSplit(
        in child: UUID?, expectedSpace: UUID, selected: UUID, moving: UUID, layout: SplitLayout, order: [UUID],
        workspaceRevision: inout UInt64, rowsRevision: inout UInt64, commit: Bool
    ) throws -> UUID? {
        guard !visiting, let revisions = commandRevisions(in: child),
            !commit || (workspaceRevision == revision && rowsRevision == revisions.rows),
            !hasPresentedQuickView(in: child), var snapshot = commandSnapshot(in: child)
        else { throw WorkspaceStatus.invalid }
        func apply(to workspace: inout Workspace) throws -> UUID {
            guard workspace.selectedSpaceID == expectedSpace, let index = workspace.spaceIndex(expectedSpace),
                workspace.spaces[index].selectedTabID == selected
            else { throw WorkspaceStatus.invalid }
            let space = workspace.spaces[index]
            let existing = space.visibleTabIDs
            let incoming = !existing.contains(moving)
            guard order.count == layout.tileCount, (2...SplitLayout.limit).contains(order.count),
                Set(order).count == order.count, order.contains(moving),
                Set(order) == Set(existing + (incoming ? [moving] : [])),
                !incoming || space.split(containing: moving) == nil
            else { throw WorkspaceStatus.invalid }
            try validateSplitMembers(order, in: workspace, space: index)
            guard
                workspace.spaces[index].applySplit(
                    order, layout: layout, focus: moving, beside: space.activeSplit?.anchor ?? selected),
                workspace.selectTab(moving, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
            return moving
        }
        if !commit {
            _ = try apply(to: &snapshot)
            workspaceRevision = revision
            rowsRevision = revisions.rows
            return nil
        }
        return try mutate(in: child ?? session.primaryWindowID) { try apply(to: &$0) }
    }

    func dropRegularSplitTab(
        in child: UUID?, expectedSpace: UUID, selected: UUID, moving: UUID,
        placement: Int32, anchor: UUID?,
        workspaceRevision: inout UInt64, rowsRevision: inout UInt64, commit: Bool
    ) throws -> UUID? {
        guard !visiting, let revisions = commandRevisions(in: child),
            !commit || (workspaceRevision == revision && rowsRevision == revisions.rows),
            !hasPresentedQuickView(in: child), var snapshot = commandSnapshot(in: child)
        else { throw WorkspaceStatus.invalid }
        func apply(to workspace: inout Workspace) throws -> UUID {
            guard workspace.selectedSpaceID == expectedSpace, let index = workspace.spaceIndex(expectedSpace),
                workspace.spaces[index].selectedTabID == selected,
                let source = workspace.tabLocation(moving), source.space == index
            else { throw WorkspaceStatus.invalid }
            if (7...11).contains(placement) {
                guard let anchor,
                    let plan = workspace.spaces[index].splitDrop(moving: moving, beside: anchor, at: Int(placement - 7))
                else { throw WorkspaceStatus.invalid }
                try validateSplitMembers(plan.ids, in: workspace, space: index)
                guard
                    workspace.spaces[index].applySplit(
                        plan.ids, layout: plan.layout, focus: moving, beside: plan.anchor),
                    workspace.selectTab(moving, visitedAt: Date())
                else { throw WorkspaceStatus.invalid }
                return moving
            }
            guard let group = workspace.spaces[index].activeSplit, group.tabIDs.contains(moving) else {
                throw WorkspaceStatus.invalid
            }
            let original = workspace.spaces[index].tabs[source.tab]
            var affected = group.tabIDs
            if let anchor, placement == 4 || placement == 5 {
                guard let target = workspace.tabLocation(anchor), target.space == index, anchor != moving else {
                    throw WorkspaceStatus.invalid
                }
                affected += workspace.spaces[index].split(containing: anchor)?.tabIDs ?? [anchor]
            }
            try validateSplitMembers(Array(Set(affected)), in: workspace, space: index)
            guard let survivor = workspace.spaces[index].removeSplitTab(moving) else {
                throw WorkspaceStatus.invalid
            }
            if selected == moving { workspace.spaces[index].selectedTabID = survivor }
            let space = workspace.spaces[index]
            let destination: TabPlacement
            let insertion: (tab: UUID?, folder: UUID?)
            switch placement {
            case 0, 1, 3:
                guard anchor == nil else { throw WorkspaceStatus.invalid }
                destination = placement == 0 ? .pins : placement == 1 ? .essentials : .tabs
                insertion = (nil, nil)
            case 2, 6:
                guard let anchor, space.folders.contains(where: { $0.id == anchor }) else {
                    throw WorkspaceStatus.invalid
                }
                destination = .folder(anchor)
                insertion = try space.desktopAnchor(
                    placement == 6 ? anchor : nil, in: destination, excluding: [moving])
            case 4, 5:
                guard let anchor, let target = space.tabs.first(where: { $0.id == anchor }) else {
                    throw WorkspaceStatus.invalid
                }
                destination =
                    target.isEssential && space.split(containing: anchor) == nil
                    ? .essentials : space.dropPlacement(for: target)
                let siblings = space.dropMembers(in: destination, excluding: moving)
                guard let position = siblings.firstIndex(where: { $0.id == anchor }) else {
                    throw WorkspaceStatus.invalid
                }
                if destination == .tabs || destination == .essentials {
                    insertion = (placement == 5 ? siblings.dropFirst(position + 1).first?.id : anchor, nil)
                } else {
                    insertion = try space.desktopAnchor(
                        anchor, in: destination, excluding: [moving], after: placement == 5)
                }
            default: throw WorkspaceStatus.invalid
            }
            let request = TabTransfer(
                tabID: moving, destinationID: expectedSpace, placement: destination, before: insertion.tab,
                activate: false, beforeFolder: insertion.folder)
            guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true),
                !plan.replacesIdentity,
                var updated = plan.applying(to: workspace, replacementID: moving, hasLivePage: true),
                let position = updated.tabLocation(moving)
            else { throw WorkspaceStatus.unsupported }
            let originalPlacement: TabPlacement =
                original.isEssential
                ? .essentials
                : original.folderID.map(TabPlacement.folder) ?? (original.pinned ? .pins : .tabs)
            if originalPlacement == destination { updated.spaces[index].tabs[position.tab] = original }
            workspace = updated
            guard let focused = workspace.spaces[index].selectedTabID else { throw WorkspaceStatus.invalid }
            return focused
        }
        if !commit {
            _ = try apply(to: &snapshot)
            workspaceRevision = revision
            rowsRevision = revisions.rows
            return nil
        }
        return try mutate(in: child ?? session.primaryWindowID) { try apply(to: &$0) }
    }

    func submitScopedSplitCommand(
        in child: UUID?, space: UUID, selected: UUID, split: AvenSplit?, tab: UUID?, url: URL?
    ) throws -> UUID {
        try validateSplitCommand(in: child, space: space, selected: selected, split: split)
        return try mutate(in: child ?? session.primaryWindowID) { workspace in
            guard let index = workspace.spaceIndex(space) else { throw WorkspaceStatus.invalid }
            if let tab {
                try validateSplitMembers([tab], in: workspace, space: index)
                try workspace.addDesktopSplitPane(tab, beside: selected, layout: "", in: index)
                return tab
            }
            guard let url else { throw WorkspaceStatus.invalid }
            return try workspace.appendScopedDesktopSplitPage(url, beside: selected, in: index)
        }
    }

    func commandSnapshot(in child: UUID?) -> Workspace? {
        rawCommandSnapshot(in: child).map(protectedAccess.presentation)
    }

    func rawCommandSnapshot(in child: UUID?) -> Workspace? {
        session.snapshot(in: child ?? session.primaryWindowID)
    }

    func profileIsAccessible(_ profile: UUID) -> Bool {
        rawSnapshot.map { protectedAccess.isProfileAccessible(profile, in: $0) } ?? false
    }

    func spaceIsAccessible(_ space: UUID) -> Bool {
        rawSnapshot?.spaces.first(where: { $0.id == space }).map(protectedAccess.isAccessible) ?? false
    }

    func protectedAccessChanged() {
        protectedAccessRevision &+= 1
        integrations.reads.prune(self)
        revision &+= 1
        commandContextRevision &+= 1
        for id in childRevisions.keys {
            childRevisions[id]?.rows &+= 1
            childRevisions[id]?.context &+= 1
        }
    }

    func commandRevisions(in child: UUID?) -> Revisions? {
        if let child { return childRevisions[child] }
        return Revisions(rows: revision, context: commandContextRevision)
    }

    func changeSpaceProfile(
        operation: Int32, from child: DesktopRegularWindow?, space: UUID, sourceProfile: UUID,
        targetProfile: UUID?, name: String, icon: String?, ticket: inout UInt64,
        manager: Bool = false, supportsDetach: Bool = true,
        visit: (UUID, [(UUID, UUID?, URL)]) -> Void
    ) throws {
        let window = child?.id ?? session.primaryWindowID
        guard !visiting, child == nil || child?.owner === self,
            let revisions = commandRevisions(in: child?.id), let current = rawCommandSnapshot(in: child?.id)
        else { throw WorkspaceStatus.invalid }
        if operation == 2 {
            guard let plan = spaceProfilePlans[window], plan.operation == .profile,
                plan.token == ticket, plan.space == space
            else { throw WorkspaceStatus.invalid }
            spaceProfilePlans.removeValue(forKey: window)
            ticket = 0
            return
        }
        guard operation == 0 || operation == 1,
            manager || current.selectedSpaceID == space, let index = current.spaceIndex(space),
            current.spaces[index].profileID == sourceProfile, current.spaces[index].protection == nil,
            protectedAccess.isAccessible(current.spaces[index])
        else { throw WorkspaceStatus.invalid }
        let plan: SpaceProfilePlan
        if operation == 0 {
            if ticket != 0 {
                guard let menu = spaceProfilePlans[window], menu.operation == .profile, menu.token == ticket,
                    menu.space == space, menu.revision == revision, menu.rows == revisions.rows,
                    menu.original == current
                else { throw WorkspaceStatus.invalid }
            }
            // A new request invalidates the previous menu/request for this exact owner.
            spaceProfilePlans.removeValue(forKey: window)
            guard nextSpaceProfileToken < UInt64.max else { throw WorkspaceStatus.unsupported }
            let source = current.spaces[index]
            let detached = targetProfile == sourceProfile ? [] : source.liveFolderTabIDs
            guard supportsDetach || detached.isEmpty else { throw WorkspaceStatus.unsupported }
            if targetProfile == nil {
                let created = try mutate(in: window) { workspace in
                    guard let profile = workspace.addProfile(name: name, icon: icon, isPrivate: false, spaceID: space)
                    else { throw WorkspaceStatus.invalid }
                    return profile.id
                }
                // Create is durable independently of the later assignment/unload decision.
                ticket = 0
                return try changeSpaceProfile(
                    operation: 0, from: child, space: space, sourceProfile: sourceProfile,
                    targetProfile: created, name: "", icon: nil, ticket: &ticket, manager: manager,
                    supportsDetach: supportsDetach, visit: visit)
            }
            guard let profile = targetProfile, name.isEmpty, icon == nil,
                current.profilesAvailable(toSpace: space).contains(where: { $0.id == profile }),
                profileIsAccessible(profile)
            else { throw WorkspaceStatus.invalid }
            var updated = current
            let replacements = profile == sourceProfile ? [] : updated.changeSpaceProfile(at: index, to: profile)
            let retiring = Set(replacements.map { $0.0 }).union(detached)
            guard retiring.allSatisfy({ canManageTab($0, in: space, workspace: current) }) else {
                throw WorkspaceStatus.busy
            }
            nextSpaceProfileToken += 1
            plan = SpaceProfilePlan(
                token: nextSpaceProfileToken, revision: revision, rows: revisions.rows,
                original: current, updated: updated, space: space, profile: profile, replacements: replacements,
                retiring: source.tabs.map(\.id).filter(retiring.contains))
            spaceProfilePlans[window] = plan
            ticket = plan.token
        } else {
            guard let prepared = spaceProfilePlans[window], prepared.operation == .profile, prepared.token == ticket
            else { throw WorkspaceStatus.invalid }
            spaceProfilePlans.removeValue(forKey: window)
            guard prepared.space == space, prepared.revision == revision, prepared.rows == revisions.rows,
                prepared.original == current, profileIsAccessible(prepared.profile),
                prepared.retiring.allSatisfy({ canManageTab($0, in: space, workspace: current) })
            else { throw WorkspaceStatus.invalid }
            plan = prepared
        }
        let replacements = Dictionary(uniqueKeysWithValues: plan.replacements.map { ($0.previous, $0.next) })
        let retiring = Set(plan.retiring)
        let mappings = current.spaces[index].tabs.compactMap { tab -> (UUID, UUID?, URL)? in
            guard retiring.contains(tab.id) else { return nil }
            return (tab.id, replacements[tab.id], tab.url)
        }
        guard mappings.count == plan.retiring.count else { throw WorkspaceStatus.invalid }
        if operation == 1 {
            _ = try mutate(
                in: window, replacingOutsideTabs: { $0 }, detachingLiveFolderTabs: plan.detachedLiveFolderTabs
            ) { workspace in
                workspace = plan.updated
                return plan.replacements
            }
            ticket = 0
        }
        visiting = true
        defer { visiting = false }
        visit(plan.profile, mappings)
    }

    func selectRegularWindow(id: UUID, action value: Int32, target: String) throws {
        guard let action = Action(rawValue: value), action == .selectSpace || action == .selectTab
        else { throw WorkspaceStatus.invalid }
        _ = try mutate(in: id) { workspace in
            try apply(action, id: target, value: "", argument: "", workspace: &workspace)
        }
    }

    func updateNavigationFavicon(
        in child: UUID?, tab: UUID, expectedURL: String, address: String, title: String, profile: UUID, favicon: Data
    ) throws {
        guard !visiting, tabCloses[tab] == nil else { throw WorkspaceStatus.invalid }
        let url = try browserURL(address)
        guard WebsiteProfile.host(of: url) != nil else { throw WorkspaceStatus.unsupported }
        try mutate(in: child ?? session.primaryWindowID) { workspace in
            guard let position = workspace.tabLocation(tab),
                workspace.spaces[position.space].tabs[position.tab].url.absoluteString == expectedURL,
                workspace.spaces[position.space].tabs[position.tab].pendingWebNavigation != true
            else { throw WorkspaceStatus.invalid }
            switch navigationProfile(in: workspace, url: url, contextProfile: profile, tab: tab) {
            case .allowed: break
            case .invalid: throw WorkspaceStatus.invalid
            case .profileMismatch: throw WorkspaceStatus.unsupported
            }
            try workspace.updateDesktopTab(tab, url: url, title: title, isPrivate: false, favicon: favicon)
        }
    }

    func returnUnloadedPin(
        in child: UUID?, expectedSpace: UUID, tab: UUID, expectedURL: String,
        expectedDestination: String, profile: UUID
    ) throws {
        try mutate(in: child ?? session.primaryWindowID) { workspace in
            // The Manager may select a pin in another Space. Only an explicit return
            // can open an Essential here. The ordinary sidebar query stays row-only.
            guard let position = workspace.tabLocation(tab),
                protectedAccess.isAccessible(workspace.spaces[position.space]),
                let destination = desktopPinnedReturnURL(
                    in: workspace, spaceID: expectedSpace, tabID: tab, selecting: true),
                destination == expectedDestination,
                workspace.spaces[position.space].tabs[position.tab].url.absoluteString == expectedURL,
                workspace.spaces[position.space].tabs[position.tab].pendingWebNavigation != true,
                let route = closeRoute(for: tab, in: workspace)
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
            let url = try browserURL(destination)
            switch navigationProfile(in: workspace, url: url, contextProfile: profile, tab: tab) {
            case .allowed: break
            case .invalid: throw WorkspaceStatus.invalid
            case .profileMismatch: throw WorkspaceStatus.unsupported
            }
            let original = workspace.spaces[position.space].tabs[position.tab]
            workspace.spaces[position.space].tabs[position.tab].url = url
            workspace.spaces[position.space].tabs[position.tab].title = original.pinnedTitle ?? original.title
            guard workspace.selectTab(tab, visitedAt: Date()) else { throw WorkspaceStatus.invalid }
        }
    }

    func applyRegularWindowNavigation(
        in child: UUID, action value: Int32, id: String, address: String, title: String, profile: UUID
    ) throws -> UUID? {
        guard let action = Action(rawValue: value), [.addTab, .updateTab, .openPickedFile].contains(action)
        else { throw WorkspaceStatus.invalid }
        return try mutate(in: child) { workspace in
            guard let target = UUID(uuidString: id), action == .updateTab || target == workspace.selectedSpaceID
            else { throw WorkspaceStatus.invalid }
            if action == .openPickedFile {
                guard UUID(uuidString: title) == profile else { throw WorkspaceStatus.invalid }
                return try apply(action, id: id, value: address, argument: title, workspace: &workspace)
            }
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

    func beginQuickView(source: UUID, page: UUID, profile: UUID, in child: UUID?) -> UUID? {
        let window = child ?? session.primaryWindowID
        guard !visiting, profileIsAccessible(profile),
            !quickViews.values.contains(where: { $0.window == window && $0.source == source }),
            !auxiliaryPages.contains(page), tabCloses[source] == nil,
            let lifecycle = session.auxiliarySessions(in: window)
        else { return nil }
        let id = UUID()
        // Desktop presentation follows selection; retained children remain registered.
        let previous = lifecycle.quickViewID
        if let previous { lifecycle.suspendQuickView(previous) }
        guard lifecycle.register(id, kind: .quickView(source: source)) else {
            if let previous { _ = lifecycle.resumeQuickView(previous) }
            return nil
        }
        quickViews[id] = (window, source, page, profile, nil)
        auxiliaryPages.insert(page)
        return id
    }

    /// DesktopQuickViewActions checks host admission and the selected source. Windows can
    /// remount its retained child without changing the lifecycle's last registered quickViewID.
    func matchesQuickView(id: UUID, page: UUID, source: UUID, profile: UUID, window: UUID) -> Bool {
        guard !visiting, let preview = quickViews[id], preview.window == window,
            preview.source == source, preview.profile == profile, preview.page == page,
            preview.closeRequest == nil, tabCloses[source] == nil, profileIsAccessible(profile),
            !quickViews.contains(where: { $0.key != id && $0.value.window == window && $0.value.source == source }),
            let lifecycle = session.auxiliarySessions(in: window)
        else { return false }
        return lifecycle.owner(of: id) == source && !lifecycle.isClosing(id)
    }

    func retainsQuickView(source: UUID, profile: UUID, in child: UUID?) -> Bool {
        quickViews.values.contains {
            $0.window == (child ?? session.primaryWindowID) && $0.source == source && $0.profile == profile
        }
    }

    func requestQuickViewClose(id: UUID, page: UUID, in child: UUID?) -> UUID? {
        let window = child ?? session.primaryWindowID
        guard !visiting, quickViews[id]?.window == window, quickViews[id]?.page == page,
            let lifecycle = session.auxiliarySessions(in: window),
            case .approve(let request) = lifecycle.requestClose(id, page: page)
        else { return nil }
        quickViews[id]?.closeRequest = request
        return request
    }

    func finishQuickViewClose(id: UUID, page: UUID, request: UUID, closed: Bool, in child: UUID?) -> Bool {
        let window = child ?? session.primaryWindowID
        guard !visiting, quickViews[id]?.window == window, quickViews[id]?.page == page,
            quickViews[id]?.closeRequest == request,
            let lifecycle = session.auxiliarySessions(in: window)
        else { return false }
        let approved = lifecycle.approveClose(request, session: id, allowed: closed, page: page)
        if !closed {
            quickViews[id]?.closeRequest = nil
            return !lifecycle.isClosing(id)
        }
        guard approved, lifecycle.commitClose(request, session: id, page: page) else { return false }
        quickViews[id] = nil
        return true
    }

    func discardQuickView(id: UUID, page: UUID, in child: UUID?) -> Bool {
        let window = child ?? session.primaryWindowID
        guard !visiting, quickViews[id]?.window == window, quickViews[id]?.page == page,
            let lifecycle = session.auxiliarySessions(in: window), !lifecycle.isClosing(id)
        else { return false }
        lifecycle.remove(id)
        quickViews[id] = nil
        return true
    }

    func promoteQuickView(id: UUID, page: UUID, profile: UUID, address: String, title: String, in child: UUID?) throws
        -> UUID
    {
        let window = child ?? session.primaryWindowID
        guard !visiting, let preview = quickViews[id], preview.window == window, preview.page == page,
            preview.closeRequest == nil,
            let lifecycle = session.auxiliarySessions(in: window),
            !lifecycle.isClosing(id), let source = lifecycle.owner(of: id)
        else { throw WorkspaceStatus.invalid }

        try mutate(in: window) { workspace in
            guard let active = workspace.spaceIndex(workspace.selectedSpaceID),
                workspace.spaces[active].visibleTabIDs.contains(source)
            else { throw WorkspaceStatus.invalid }
            guard profile == preview.profile, profileIsAccessible(profile) else {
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
        quickViews[id] = nil
        return id
    }

    fileprivate func apply(_ action: Action, id: String, value: String, argument: String) throws -> UUID? {
        var resetPins: [UUID] = []
        if action == .closeTab, let tab = UUID(uuidString: id), let workspace = snapshot,
            closeRoute(for: tab, in: workspace)?.pinned == true
        {
            resetPins = [tab]
        }
        return try mutate(in: session.primaryWindowID, deselectOutside: resetPins) { workspace in
            try apply(action, id: id, value: value, argument: argument, workspace: &workspace)
        }
    }

    fileprivate func createProfileSpace(name: String, icon: String?, in expectedSpace: UUID) throws -> UUID {
        try mutate { workspace in
            guard workspace.selectedSpaceID == expectedSpace else { throw WorkspaceStatus.invalid }
            return try addProfileSpace(name: name, icon: icon, workspace: &workspace)
        }
    }

    private func addProfileSpace(name: String, icon: String?, workspace: inout Workspace) throws -> UUID {
        guard let profile = workspace.addProfile(name: name, icon: icon, isPrivate: false),
            let space = workspace.addSpace(name: profile.name, profileID: profile.id, isPrivate: false)
        else { throw WorkspaceStatus.invalid }
        return space
    }

    func createRegularWindowEntry(
        in child: UUID, expectedSpace: UUID, expectedProfile: UUID, action: Action,
        targetProfile: String, name: String, icon: String
    ) throws -> UUID {
        try mutate(in: child) { workspace in
            guard workspace.selectedSpaceID == expectedSpace,
                let selected = workspace.spaceIndex(expectedSpace),
                workspace.spaces[selected].profileID == expectedProfile,
                workspace.profiles.contains(where: { $0.id == expectedProfile })
            else { throw WorkspaceStatus.invalid }
            switch action {
            case .addFolder:
                guard targetProfile.isEmpty, icon.isEmpty,
                    let folder = try apply(.addFolder, id: "", value: name, argument: "", workspace: &workspace)
                else { throw WorkspaceStatus.invalid }
                return folder
            case .addSpace:
                guard UUID(uuidString: targetProfile) != nil, icon.isEmpty,
                    let space = try apply(
                        .addSpace, id: targetProfile, value: name, argument: "", workspace: &workspace)
                else { throw WorkspaceStatus.invalid }
                return space
            case .addProfile:
                guard targetProfile.isEmpty else { throw WorkspaceStatus.invalid }
                return try addProfileSpace(name: name, icon: icon.isEmpty ? nil : icon, workspace: &workspace)
            default: throw WorkspaceStatus.invalid
            }
        }
    }

    func restoreArchive(_ id: UUID, profile: UUID, from child: DesktopRegularWindow?) throws -> UUID {
        guard child == nil || child?.owner === self else { throw WorkspaceStatus.invalid }
        return try mutate(in: child?.id ?? session.primaryWindowID) {
            try $0.restoreDesktopArchive(id, in: profile)
        }
    }

    func settingsProfileHasLiveReferences(_ profile: UUID) -> Bool {
        glances.containsProfile(profile) || quickViews.values.contains { $0.profile == profile }
            || spaceProfilePlans.values.contains { $0.profile == profile }
    }

    func settingsArchiveExclusions() -> Set<UUID> {
        let windows = [session.primaryWindowID] + activeRegularWindows.map(\.id)
        let selected = windows.flatMap { session.snapshot(in: $0)?.spaces.compactMap(\.selectedTabID) ?? [] }
        return Set(selected).union(tabCloses.keys).union(session.tabsAwaitingUnload)
    }

    func openProfileSearchSettings(
        from child: DesktopRegularWindow?, expectedSpace: UUID, expectedTab: UUID?, profile: UUID
    ) throws -> UUID {
        try openProfileSettingsPage(
            from: child, expectedSpace: expectedSpace, expectedTab: expectedTab,
            profile: profile, page: .search)
    }

    func mutate<Result>(_ change: (inout Workspace) throws -> Result) throws -> Result {
        try mutate(in: session.primaryWindowID, change)
    }

    func mutate<Result>(
        in window: UUID, deselectOutside tabs: [UUID] = [],
        replacingOutside: ((Result) -> (previous: UUID, next: UUID))? = nil,
        replacingOutsideTabs: ((Result) -> [(previous: UUID, next: UUID)])? = nil,
        detachingLiveFolderTabs detached: Set<UUID> = [],
        changingProtection authorized: UUID? = nil,
        removingProfile removed: UUID? = nil,
        closingFolio: UUID? = nil, beforePublish: (() throws -> Void)? = nil,
        _ change: (inout Workspace) throws -> Result
    ) throws -> Result {
        guard !visiting, var workspace = session.snapshot(in: window), let primary = rawSnapshot
        else { throw WorkspaceStatus.invalid }
        let previous = workspace
        let result = try change(&workspace)
        if workspace != previous || !tabs.isEmpty {
            // A renderer-only batch has no authority to retire a native writer.
            // The editor's close and Trash paths preflight composition and saves.
            #if AVEN_DESKTOP_FOLIO
                for space in previous.spaces {
                    // An authorized lock replaces the entire unsealed Space with its
                    // sealed placeholder. A local pane cannot postpone access loss.
                    if space.id == authorized, previous.unsealedSpaces.contains(space.id),
                        !workspace.unsealedSpaces.contains(space.id)
                    {
                        continue
                    }
                    for tab in space.tabs where tab.folioID != nil && tab.folioID != closingFolio {
                        guard let location = workspace.tabLocation(tab.id),
                            workspace.spaces[location.space].tabs[location.tab].folioID == tab.folioID
                        else { throw WorkspaceStatus.busy }
                    }
                }
            #endif
            workspace.pruneSavedNavigation()
            guard protectedAccess.permitsMutation(from: previous, to: workspace, changingProtection: authorized)
            else { throw WorkspaceStatus.unsupported }
            let isPrimary = window == session.primaryWindowID
            var affectedChildren = isPrimary ? [UUID: Workspace]() : [window: previous]
            let updated = try session.updateWorkspace(
                workspace, in: window, deselectOutside: tabs, replacingOutside: replacingOutside?(result),
                replacingOutsideTabs: replacingOutsideTabs?(result) ?? [], detachingLiveFolderTabs: detached,
                refreshingSavedWindows: Dictionary(
                    uniqueKeysWithValues: activeRegularWindows.map { ($0.restorationID, $0.id) })
            ) { canonical in
                if isPrimary || canonical != primary || !tabs.isEmpty {
                    for child in childRevisions.keys where child != window {
                        affectedChildren[child] = session.snapshot(in: child)
                    }
                }
                if isPrimary || canonical != primary { try file.save(canonical, removingProfile: removed) }
                // File-backed native tabs retire only after the document move succeeds.
                try beforePublish?()
            }
            guard updated, let newPrimary = rawSnapshot
            else { throw WorkspaceStatus.invalid }
            protectedAccess.prune(in: newPrimary)
            #if os(Windows)
                if let removal = file.encryptedStorage?.removal, removal.sealed != newPrimary {
                    file.encryptedStorage?.removal = nil
                }
            #endif
            if previous.selectedSpaceID != workspace.selectedSpaceID,
                let old = previous.spaces.first(where: { $0.id == previous.selectedSpaceID }),
                old.protection != nil, old.protection?.storageVersion == nil
            {
                protectedAccess.lock(old.id)
                if spaceAuthentication?.identity.space == old.id {
                    spaceAuthentication = nil
                }
                protectedAccessChanged()
            }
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
        case .openPickedFile:
            guard UUID(uuidString: id) == workspace.spaces[active].id,
                UUID(uuidString: argument) == workspace.spaces[active].profileID
            else { throw WorkspaceStatus.invalid }
            let url = try desktopPickedFile(value)
            let tab = try workspace.addDesktopTab(url, title: url.lastPathComponent, in: active, isPrivate: false)
            guard let position = workspace.tabLocation(tab) else { throw WorkspaceStatus.invalid }
            let profile = workspace.spaces[active].profileID
            workspace.spaces[position.space].tabs[position.tab].recordFileSelection(in: profile)
            return tab
        case .addTab:
            let url = try browserURL(value)
            return try workspace.addDesktopTab(url, title: argument, in: active, isPrivate: false)
        case .selectTab:
            guard let tab = UUID(uuidString: id), let location = workspace.tabLocation(tab),
                workspace.spaces[location.space].tabs[location.tab].folioID == nil,
                workspace.selectTab(tab, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
        case .updateTab:
            guard let tab = UUID(uuidString: id) else { throw WorkspaceStatus.invalid }
            let url = value.isEmpty ? nil : try browserURL(value)
            try workspace.updateDesktopTab(tab, url: url, title: argument, isPrivate: false)
        case .closeTab:
            guard let tab = UUID(uuidString: id), let route = closeRoute(for: tab, in: workspace),
                let location = workspace.tabLocation(tab),
                workspace.spaces[location.space].tabs[location.tab].folioID == nil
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
            guard let tab = UUID(uuidString: id), let route = closeRoute(for: tab, in: workspace)
            else { throw WorkspaceStatus.invalid }
            guard !hasCloseConflict(tab, route: route) else { throw WorkspaceStatus.busy }
            guard workspace.renameTab(tab, name: value) else { throw WorkspaceStatus.invalid }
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

    func move(_ tab: UUID, to placement: TabPlacement, in space: Int, workspace: inout Workspace) throws {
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
        guard profileIsAccessible(contextProfile), workspace.profiles.contains(where: { $0.id == contextProfile })
        else { return .invalid }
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

    // A batch of decoration reads should not reproject every archived tab
    // for each icon. Retain only row offsets and recheck access on every read.
    func visitArchiveIcon(_ id: UUID, in child: UUID?, _ visit: (AvenTab) -> Void) {
        guard !visiting, let workspace = rawCommandSnapshot(in: child), let rows = workspace.archivedTabs else {
            return
        }
        if archiveIconIndex == nil {
            var offsets = [UUID: Int]()
            for index in rows.indices { offsets[rows[index].id] = index }
            archiveIconIndex = offsets
        }
        guard let offset = archiveIconIndex?[id], rows.indices.contains(offset) else { return }
        let row = rows[offset]
        guard row.id == id, row.tab.profileID.map({ $0 == row.profileID }) ?? true,
            protectedAccess.isProfileAccessible(row.profileID, in: workspace)
        else { return }
        visiting = true
        defer { visiting = false }
        visit(row.tab)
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
    // Live pages belong to the host. Read only collapsed members of this
    // window's presented Space and never persist a disclosure override.
    func openFolderTabs(context: UnsafeMutableRawPointer?, loaded: DesktopTabLoaded) -> Set<UUID> {
        guard let index = spaceIndex(selectedSpaceID), !spaces[index].pinsCollapsed else { return [] }
        return spaces[index].openFolderTabs(context: context, loaded: loaded)
    }
}

extension AvenSpace {
    func openFolderTabs(context: UnsafeMutableRawPointer?, loaded: DesktopTabLoaded) -> Set<UUID> {
        var collapsed = Set(folders.filter(\.collapsed).map(\.id))
        guard !collapsed.isEmpty else { return [] }
        let tree = FolderTree(pathsIn: self)
        for folder in folders where folder.parentID != nil {
            if tree.path(to: folder.id)?.contains(where: \.collapsed) == true { collapsed.insert(folder.id) }
        }
        var ids = Set<UUID>()
        for tab in standaloneTabs {
            guard let folder = tab.folderID, collapsed.contains(folder) else { continue }
            if tab.id.uuidString.withCString({ loaded(context, $0) }) == 1 { ids.insert(tab.id) }
        }
        return ids
    }
}

extension Workspace {
    func visitDesktopRows(
        _ visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?, openTabIDs: Set<UUID> = []
    ) {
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
            if active { visitSidebar(space, visitor: visitor, context: context, openTabIDs: openTabIDs) }
        }
    }

    private func visitSidebar(
        _ space: AvenSpace, visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?, openTabIDs: Set<UUID>
    ) {
        for tab in space.standaloneTabs where tab.isEssential {
            row(for: tab, in: space, kind: .essential).visit(visitor, context: context)
        }
        let tabs = Dictionary(uniqueKeysWithValues: space.tabs.map { ($0.id, $0) })
        let paths = FolderTree(pathsIn: space)
        let folders = paths.folders
        let projection = SidebarRows(space: space, manager: false, openTabIDs: openTabIDs)
        for item in projection.items {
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
                    kind: .folder, id: id.uuidString, containerID: (folder.parentID ?? space.id).uuidString,
                    title: paths.label(id), icon: folder.icon, flags: folder.desktopDisclosure(in: projection))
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
            | (tab.muted == true ? Flag.muted : 0)
            | (tab.hasFileSelection(in: space.profileID) ? Flag.pickedLocalFile : 0)
            | (kind == .tab && tab.isEssential ? Flag.essentialTab : 0)
            | tab.desktopSharedEssentialFlag
            | (tab.folioID == nil ? 0 : Flag.folio)
        return Row(
            kind: kind, id: tab.id.uuidString,
            containerID: (kind == .folderTab ? tab.folderID : nil)?.uuidString ?? space.id.uuidString,
            profileID: (tab.profileID ?? space.profileID).uuidString, title: tab.displayTitle,
            url: tab.folioID == nil ? tab.url.absoluteString : "", icon: tab.folioID?.uuidString ?? tab.icon ?? "",
            flags: flags)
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
    openDesktopWorkspace(path, supportsProtection: false, status: status, error: error)
}

func openDesktopWorkspace(
    _ path: UnsafePointer<CChar>?, supportsProtection: Bool, status: UnsafeMutablePointer<Int32>?,
    error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutableRawPointer? {
    guard let path, let value = String(validatingCString: path), !value.isEmpty else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let workspace = try DesktopWorkspace(path: value, supportsProtection: supportsProtection)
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

func desktopPinnedReturnURL(
    in workspace: Workspace, spaceID: UUID, tabID: UUID, selecting: Bool = false
) -> String? {
    guard let position = workspace.tabLocation(tabID) else { return nil }
    let owner = workspace.spaces[position.space]
    let pin = owner.tabs[position.tab]
    guard owner.id == spaceID, pin.isEssential ? selecting : workspace.selectedSpaceID == spaceID,
        owner.split(containing: tabID) == nil,
        pin.isAwayFromPinnedURL, let destination = pin.pinnedDestination, isDesktopPage(destination)
    else { return nil }
    return destination.absoluteString
}

@c(aven_core_workspace_pinned_return_url)
public func workspacePinnedReturnURL(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ tab: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
        let tab, let tabID = String(validatingCString: tab).flatMap(UUID.init(uuidString:)),
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot,
        let destination = desktopPinnedReturnURL(in: workspace, spaceID: spaceID, tabID: tabID)
    else { return nil }
    return copyString(destination)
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

@c(aven_core_workspace_visit_sidebar)
public func visitWorkspaceSidebar(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ pages: UnsafeMutableRawPointer?,
    _ loaded: DesktopTabLoaded?, _ context: UnsafeMutableRawPointer?, _ visitor: WorkspaceVisitor?
) {
    guard let visitor, let loaded else { return }
    visitRegularSnapshot(handle, child) { snapshot in
        let open = snapshot.openFolderTabs(context: pages, loaded: loaded)
        snapshot.visitDesktopRows(visitor, context: context, openTabIDs: open)
    }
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

@c(aven_core_workspace_create_profile_space)
public func createWorkspaceProfileSpace(
    _ handle: UnsafeMutableRawPointer?, _ expectedSpace: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    createWorkspaceProfileSpaceWithIcon(handle, expectedSpace, name, nil, status, error)
}

@c(aven_core_workspace_create_profile_space_with_icon)
public func createWorkspaceProfileSpaceWithIcon(
    _ handle: UnsafeMutableRawPointer?, _ expectedSpace: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ icon: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let expected = argumentText(expectedSpace).flatMap(UUID.init(uuidString:)),
            let name = argumentText(name),
            let icon = argumentText(icon)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw WorkspaceStatus.invalid }
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let space = try workspace.createProfileSpace(name: name, icon: icon.isEmpty ? nil : icon, in: expected)
        outcome(.ok, status: status, error: error)
        return copyString(space.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}
