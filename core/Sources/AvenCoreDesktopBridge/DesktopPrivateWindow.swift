import AvenCore
import Foundation

func desktopPrivateWindowProfile(in workspace: Workspace) -> AvenProfile? {
    let available = workspace.profiles.filter { workspace.protectedSpace(forProfile: $0.id) == nil }
    let selected = workspace.spaces.first(where: { $0.id == workspace.selectedSpaceID })?.profileID
    return available.first(where: { $0.id == selected }) ?? available.first
}

final class DesktopPrivateWindow {
    private weak var owner: DesktopWorkspace?
    private let session: BrowserSession<UUID>
    let generation = UUID()
    let parentProfileID: UUID
    private var visiting = false
    private var revision: UInt64 = 0
    private var hoverQuickView: (id: UUID, page: UUID, source: UUID, request: UUID?)?

    // Uses the existing in-memory private session; never writes the regular Workspace.
    func hoverAction(
        generation expected: UUID, action: Int32, source: UUID, page: UUID,
        token: UUID?, address: String, title: String
    ) -> UUID? {
        guard expected == generation, !visiting, let workspace = snapshot,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID)
        else { return nil }
        switch action {
        case 0:
            guard hoverQuickView == nil, token == nil,
                workspace.spaces[0].selectedTabID == source
            else { return nil }
            let id = UUID()
            guard lifecycle.register(id, kind: .quickView(source: source)) else { return nil }
            hoverQuickView = (id, page, source, nil)
            return id
        case 1:
            guard let preview = hoverQuickView, preview.id == source, preview.page == page,
                preview.request == nil, token == nil,
                case .approve(let request) = lifecycle.requestClose(source, page: page)
            else { return nil }
            hoverQuickView?.request = request
            return request
        case 2, 3:
            guard let preview = hoverQuickView, preview.id == source, preview.page == page,
                let token, preview.request == token
            else { return nil }
            let allowed = action == 3
            let approved = lifecycle.approveClose(token, session: source, allowed: allowed, page: page)
            if allowed {
                guard approved, lifecycle.commitClose(token, session: source, page: page) else { return nil }
                hoverQuickView = nil
            } else {
                guard !lifecycle.isClosing(source) else { return nil }
                hoverQuickView?.request = nil
            }
            return source
        case 4:
            guard let preview = hoverQuickView, preview.id == source, preview.page == page,
                preview.request == nil, token == nil, !lifecycle.isClosing(source)
            else { return nil }
            lifecycle.remove(source)
            hoverQuickView = nil
            return source
        case 5:
            guard let preview = hoverQuickView, preview.id == source, preview.page == page,
                preview.request == nil, token == nil, !lifecycle.isClosing(source),
                workspace.spaces[0].selectedTabID == preview.source,
                let url = try? browserURL(address)
            else { return nil }
            var next = workspace
            let space = next.spaces[0]
            guard
                next.adoptAuxiliaryTab(
                    source, url: url, title: title, profile: space.profileID,
                    inSpace: space.id, isPrivate: true, visitedAt: Date()),
                next.selectTab(source, visitedAt: Date())
            else { return nil }
            revision &+= 1
            session.updateWorkspace(next, in: session.primaryWindowID)
            lifecycle.remove(source)
            hoverQuickView = nil
            return source
        default:
            return nil
        }
    }

    init(owner: DesktopWorkspace, source: Workspace) throws {
        guard let parent = desktopPrivateWindowProfile(in: source)
        else { throw WorkspaceStatus.invalid }
        self.owner = owner
        parentProfileID = parent.id
        var preferences = ProfilePreferences()
        if let source = parent.preferences {
            preferences.searchEngine = source.searchEngine
            preferences.searchProviders = source.searchProviders
            preferences.newDocument = source.newDocument
        }
        preferences.suggestions = false
        var profile = AvenProfile(name: "Private")
        profile.preferences = preferences
        let space = AvenSpace(name: "Private Browsing", symbol: "eye.slash.fill", profileID: profile.id)
        var workspace = Workspace()
        workspace.profiles = [profile]
        workspace.spaces = [space]
        workspace.selectedSpaceID = space.id
        workspace.sidebarPosition = source.sidebarPosition
        session = BrowserSession(workspace: workspace, isPrivate: true)
    }

    // Inherits the initiating profile's setting when this ephemeral session is
    // created, matching the existing private search preference inheritance.
    func newDocumentURL(generation expected: UUID, selected: UUID?) -> URL? {
        guard expected == generation, !visiting, hoverQuickView == nil,
            let owner, owner.profileIsAccessible(parentProfileID), let workspace = snapshot,
            workspace.spaces.first?.selectedTabID == selected,
            case .openProfileURL(let url, let profile) = workspace.commandIntent(
                .newDocument,
                context: BrowserCommandContext(selectedTab: selected), isPrivate: true),
            profile == workspace.spaces.first?.profileID, url.scheme == "https", url.host != nil
        else { return nil }
        return url
    }

    // All Split state belongs to this existing ephemeral session; no owner/file mutation.
    func split(
        phase: Int32, operation: Int32, selected: UUID?, target: UUID,
        value: String, order: [UUID], expectedRevision: inout UInt64
    ) throws -> UUID? {
        guard phase == 0 || phase == 1, !visiting, hoverQuickView == nil,
            phase == 0 || expectedRevision == revision, var next = snapshot,
            next.spaces.count == 1, next.profiles.count == 1,
            next.spaces[0].selectedTabID == selected
        else { throw WorkspaceStatus.invalid }
        let before = next
        let space = next.spaces[0]
        func validate(_ ids: [UUID]) throws {
            guard !ids.isEmpty else { throw WorkspaceStatus.invalid }
            for id in ids {
                guard let tab = space.tabs.first(where: { $0.id == id }), !tab.pinned,
                    !tab.isEssential, tab.folderID == nil, tab.pendingWebNavigation != true,
                    next.permitsDesktopSplitPane(tab, in: space, isPrivate: true)
                else { throw WorkspaceStatus.unsupported }
            }
        }
        if let command = DesktopSplitOperation(rawValue: operation) {
            guard command == .closeGroup || order.isEmpty else { throw WorkspaceStatus.invalid }
            let affected: [UUID]
            if command == .open {
                affected = Array(Set(space.visibleTabIDs + (space.split(containing: target)?.tabIDs ?? [target])))
            } else if command == .detach {
                guard let group = space.split(containing: target) else { throw WorkspaceStatus.invalid }
                affected = group.tabIDs
            } else {
                guard let group = space.splits.first(where: { $0.id == target }) else { throw WorkspaceStatus.invalid }
                affected = group.tabIDs
            }
            if command == .closeGroup, order != affected { throw WorkspaceStatus.invalid }
            try validate(affected)
            _ = try next.applyScopedDesktopSplit(command, target: target, layout: value, in: 0, isPrivate: true)
        } else if operation == 16 {
            guard value.isEmpty, order.isEmpty, space.split(containing: target) != nil else {
                throw WorkspaceStatus.invalid
            }
            try validate([target])
            guard let copy = next.duplicateTab(target, websiteProfile: nil), next.selectTab(copy, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
        } else if operation == 17 {
            guard value.isEmpty, let group = space.split(containing: target), order == group.tabIDs,
                let tab = space.tabs.first(where: { $0.id == target })
            else { throw WorkspaceStatus.invalid }
            try validate(order)
            guard next.finishClosing(tab, selectNext: true) != nil else { throw WorkspaceStatus.invalid }
        } else if operation == 9 {
            guard let layout = SplitLayout(rawValue: value), (2...4).contains(order.count),
                order.count == layout.tileCount, Set(order).count == order.count, order.contains(target),
                Set(order) == Set(space.visibleTabIDs + (space.visibleTabIDs.contains(target) ? [] : [target])),
                space.visibleTabIDs.contains(target) || space.split(containing: target) == nil
            else { throw WorkspaceStatus.invalid }
            try validate(order)
            guard next.spaces[0].applySplit(order, layout: layout, focus: target, beside: space.activeSplit?.anchor),
                next.selectTab(target, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
        } else if operation == 10 || operation == 11 {
            guard order.count <= 1, value.isEmpty else { throw WorkspaceStatus.invalid }
            let group = space.split(containing: target)
            guard group == nil || group?.id == space.activeSplit?.id else { throw WorkspaceStatus.invalid }
            let anchor = order.first
            try validate((group?.tabIDs ?? [target]) + (anchor.map { [$0] } ?? []))
            guard anchor != target else { throw WorkspaceStatus.invalid }
            if group != nil {
                guard let survivor = next.spaces[0].removeSplitTab(target) else { throw WorkspaceStatus.invalid }
                if selected == target { next.spaces[0].selectedTabID = survivor }
            }
            let siblings = next.spaces[0].dropMembers(in: .tabs, excluding: target)
            let position = anchor.flatMap { id in siblings.firstIndex { $0.id == id } }
            guard anchor == nil || position != nil else { throw WorkspaceStatus.invalid }
            let beforeID = operation == 11 ? position.flatMap { siblings.dropFirst($0 + 1).first?.id } : anchor
            let request = TabTransfer(
                tabID: target, destinationID: space.id, placement: .tabs, before: beforeID, activate: false)
            guard case .ready(let plan) = request.decide(in: next, isPrivate: true, hasLivePage: true),
                !plan.replacesIdentity,
                let placed = plan.applying(to: next, replacementID: target, hasLivePage: true)
            else { throw WorkspaceStatus.invalid }
            next = placed
        } else if operation == 12 || operation == 14 {
            guard order.isEmpty, let selected, space.visibleTabIDs.contains(target),
                space.visibleTabIDs.count < SplitLayout.limit
            else {
                throw WorkspaceStatus.invalid
            }
            try validate(space.visibleTabIDs)
            if operation == 14 {
                guard phase == 0, value.isEmpty else { throw WorkspaceStatus.invalid }
            } else {
                let tab = try next.addDesktopTab(browserURL(value), title: "", in: 0, isPrivate: true)
                try next.addDesktopSplitPane(tab, beside: selected, layout: "", in: 0, isPrivate: true)
            }
        } else if operation == 13 {
            guard phase == 0, order.isEmpty, value.isEmpty else { throw WorkspaceStatus.invalid }
            try validate(Array(Set(space.visibleTabIDs + (space.split(containing: target)?.tabIDs ?? [target]))))
        } else {
            throw WorkspaceStatus.unsupported
        }
        expectedRevision = revision
        if phase == 0 { return nil }
        if next != before {
            revision &+= 1
            session.updateWorkspace(next, in: session.primaryWindowID)
        }
        return next.spaces[0].selectedTabID
    }

    func visitSplits(_ visitor: DesktopSplitVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting, let snapshot else { return }
        visiting = true
        defer { visiting = false }
        visitSplitRows(in: snapshot.spaces[0], context: context, visitor: visitor)
    }

    static func fromHandle(_ handle: OpaquePointer) -> DesktopPrivateWindow {
        Unmanaged<DesktopPrivateWindow>.fromOpaque(UnsafeRawPointer(handle)).takeUnretainedValue()
    }

    var windowsShortcutOverrides: [String: ShortcutOverride]? {
        owner?.snapshot?.shortcutOverrides(for: .windows)
    }

    func switcherSource(generation expected: UUID) -> DesktopTabSwitcher.Source? {
        guard expected == generation, let preferences = addressPreferences, let owner,
            owner.profileIsAccessible(parentProfileID), let snapshot
        else { return nil }
        return .init(
            workspace: snapshot, preferences: preferences.tabSwitcher, access: owner.protectedAccessRevision)
    }

    var addressPreferences: BrowserPreferences? {
        guard !visiting, let owner, !owner.visiting, let workspace = owner.snapshot else { return nil }
        return workspace.preferences ?? BrowserPreferences()
    }

    var snapshot: Workspace? {
        guard owner != nil else { return nil }
        return session.snapshot(in: session.primaryWindowID)
    }

    func applicationQuitPreviewStamp(id: UUID, page: UUID) -> String? {
        guard owner != nil, !visiting, let preview = hoverQuickView,
            preview.id == id, preview.page == page, preview.request == nil,
            let lifecycle = session.auxiliarySessions(in: session.primaryWindowID), !lifecycle.isClosing(id)
        else { return nil }
        return "\(generation.uuidString)|\(revision)|\(id.uuidString)|\(page.uuidString)|\(preview.source.uuidString)"
    }

    var commandRevisions: DesktopWorkspace.Revisions? {
        guard owner != nil else { return nil }
        return .init(rows: revision, context: revision)
    }

    func visit(_ visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting, let snapshot else { return }
        visiting = true
        defer { visiting = false }
        snapshot.visitDesktopRows(visitor, context: context)
    }

    func checkNavigation(address: String, tab: String) -> NavigationProfileDecision {
        guard let workspace = snapshot, let url = try? browserURL(address) else { return .invalid }
        if !tab.isEmpty {
            guard let id = UUID(uuidString: tab),
                case .load = workspace.navigationAction(tab: id, to: url, originatingProfile: nil, isPrivate: true)
            else { return .invalid }
        }
        return .allowed
    }

    func apply(_ action: Action, id: String, value: String, argument: String) throws -> UUID? {
        guard !visiting, let before = snapshot,
            let index = before.spaceIndex(before.selectedSpaceID)
        else { throw WorkspaceStatus.invalid }
        guard hoverQuickView == nil || action == .updateTab else { throw WorkspaceStatus.unsupported }
        var workspace = before
        var newTab: UUID?
        switch action {
        case .addTab:
            guard UUID(uuidString: id) == workspace.selectedSpaceID else { throw WorkspaceStatus.invalid }
            newTab = try workspace.addDesktopTab(browserURL(value), title: argument, in: index, isPrivate: true)
        case .updateTab:
            guard let tab = UUID(uuidString: id) else { throw WorkspaceStatus.invalid }
            try workspace.updateDesktopTab(
                tab, url: value.isEmpty ? nil : browserURL(value), title: argument, isPrivate: true)
        case .selectTab:
            guard let tab = UUID(uuidString: id), value.isEmpty, argument.isEmpty,
                workspace.selectTab(tab, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
        case .closeTab:
            // The native caller confirms unload for the exact live page before committing here.
            guard value.isEmpty, argument.isEmpty, let tabID = UUID(uuidString: id),
                let tab = workspace.spaces[index].tabs.first(where: { $0.id == tabID && !$0.pinned }),
                workspace.finishClosing(tab, selectNext: true) != nil
            else { throw WorkspaceStatus.invalid }
        case .setSidebarVisible:
            guard id.isEmpty, argument.isEmpty, value == "true" || value == "false"
            else { throw WorkspaceStatus.invalid }
            workspace.sidebarVisible = value == "true"
        case .setSidebarPosition:
            guard id.isEmpty, argument.isEmpty, let position = SidebarPosition(rawValue: value)
            else { throw WorkspaceStatus.invalid }
            workspace.sidebarPosition = position
        default:
            throw WorkspaceStatus.unsupported
        }
        if workspace != before {
            revision &+= 1
            session.updateWorkspace(workspace, in: session.primaryWindowID)
        }
        return newTab
    }
}

extension DesktopPrivateWindow {
    private func splitSizingState(_ id: UUID) throws -> (Workspace, AvenSplit) {
        guard !visiting, let workspace = snapshot,
            workspace.spaces.count == 1, workspace.profiles.count == 1,
            workspace.selectedSpaceID == workspace.spaces[0].id,
            workspace.spaces[0].profileID == workspace.profiles[0].id,
            let group = workspace.spaces[0].splits.first(where: { $0.id == id }),
            group.tabIDs.count == group.layout.tileCount, Set(group.tabIDs).count == group.tabIDs.count
        else { throw WorkspaceStatus.invalid }
        let space = workspace.spaces[0]
        for id in group.tabIDs {
            guard let tab = space.tabs.first(where: { $0.id == id }), !tab.pinned,
                !tab.isEssential, tab.folderID == nil,
                tab.profileID == nil || tab.profileID == space.profileID
            else { throw WorkspaceStatus.unsupported }
        }
        return (workspace, group)
    }

    func splitSizing(_ id: UUID) throws -> SplitSizing {
        let (_, group) = try splitSizingState(id)
        return group.sizing ?? .defaults(for: group.layout)
    }

    func resizeSplit(
        selected: UUID, split: UUID, sizing: SplitSizing,
        expectedRevision: inout UInt64, commit: Bool
    ) throws {
        guard hoverQuickView == nil, !commit || expectedRevision == revision else { throw WorkspaceStatus.invalid }
        let (before, group) = try splitSizingState(split)
        guard before.spaces[0].selectedTabID == selected, before.spaces[0].activeSplit?.id == split,
            sizing.isValid(for: group.layout)
        else { throw WorkspaceStatus.invalid }
        for id in group.tabIDs {
            guard let tab = before.spaces[0].tabs.first(where: { $0.id == id }), tab.pendingWebNavigation != true,
                before.permitsDesktopSplitPane(tab, in: before.spaces[0], isPrivate: true)
            else { throw WorkspaceStatus.unsupported }
        }
        var next = before
        guard next.spaces[0].resizeSplit(split, sizing: sizing) else { throw WorkspaceStatus.invalid }
        expectedRevision = revision
        if commit, next != before {
            revision &+= 1
            session.updateWorkspace(next, in: session.primaryWindowID)
        }
    }
}

@c(aven_core_workspace_private_window_profile)
public func desktopWorkspacePrivateWindowProfile(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let child = source.flatMap { owner.regularWindow(for: $0) }
    guard source == nil || child != nil, let workspace = owner.commandSnapshot(in: child?.id),
        let profile = desktopPrivateWindowProfile(in: workspace), owner.profileIsAccessible(profile.id)
    else { return nil }
    return copyString(profile.id.uuidString)
}

@c(aven_core_private_window_open)
public func openDesktopPrivateWindow(
    _ workspace: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> OpaquePointer? {
    guard let workspace else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    do {
        let window = try owner.openPrivateWindow(from: source.map(DesktopRegularWindow.fromHandle))
        outcome(.ok, status: status, error: error)
        return OpaquePointer(Unmanaged.passRetained(window).toOpaque())
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .invalid, status: status, error: error)
        return nil
    }
}

@c(aven_core_private_window_identity)
public func desktopPrivateWindowIdentity(
    _ handle: OpaquePointer?, _ generation: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ parent: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    generation?.pointee = nil
    parent?.pointee = nil
    guard let handle, let generation, let parent else { return WorkspaceStatus.invalid.rawValue }
    let window = DesktopPrivateWindow.fromHandle(handle)
    guard window.snapshot != nil else { return WorkspaceStatus.invalid.rawValue }
    generation.pointee = copyString(window.generation.uuidString)
    parent.pointee = copyString(window.parentProfileID.uuidString)
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_private_window_close)
public func closeDesktopPrivateWindow(_ handle: OpaquePointer?) {
    if let handle { Unmanaged<DesktopPrivateWindow>.fromOpaque(UnsafeRawPointer(handle)).release() }
}

@c(aven_core_private_window_visit)
public func visitDesktopPrivateWindow(
    _ handle: OpaquePointer?, _ context: UnsafeMutableRawPointer?, _ visitor: WorkspaceVisitor?
) {
    guard let handle, let visitor else { return }
    DesktopPrivateWindow.fromHandle(handle).visit(visitor, context: context)
}

private func privateWindow(_ handle: OpaquePointer?, generation: UnsafePointer<CChar>?) -> DesktopPrivateWindow? {
    guard let handle, let generation, let id = String(validatingCString: generation).flatMap(UUID.init(uuidString:))
    else { return nil }
    let window = DesktopPrivateWindow.fromHandle(handle)
    return window.generation == id ? window : nil
}

@c(aven_core_private_window_check_navigation)
public func checkDesktopPrivateWindowNavigation(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?
) -> Int32 {
    guard let window = privateWindow(handle, generation: generation),
        let address, let url = String(validatingCString: address), let tab = argumentText(tab)
    else { return NavigationProfileDecision.invalid.rawValue }
    return window.checkNavigation(address: url, tab: tab).rawValue
}

@c(aven_core_private_window_apply)
public func applyDesktopPrivateWindow(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ action: Int32, _ id: UnsafePointer<CChar>?,
    _ value: UnsafePointer<CChar>?, _ argument: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let window = privateWindow(handle, generation: generation), let action = Action(rawValue: action),
        let id = argumentText(id), let value = argumentText(value), let argument = argumentText(argument)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let result = try window.apply(action, id: id, value: value, argument: argument)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .invalid, status: status, error: error)
        return nil
    }
}
