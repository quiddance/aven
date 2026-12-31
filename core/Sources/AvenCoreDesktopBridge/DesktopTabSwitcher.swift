import AvenCore
import Foundation

/// One modifier hold on the window's owning loop. No tab activation or close effects.
final class DesktopTabSwitcher {
    enum Platform { case macOS, windows }

    /// Live window ownership from the Mac host, independent of saved window state.
    enum Ownership {
        case regular(elsewhere: Set<UUID>)
        case detached(Set<UUID>)

        fileprivate func project(_ workspace: inout Workspace) {
            for index in workspace.spaces.indices {
                switch self {
                case .regular(let elsewhere):
                    workspace.spaces[index].tabs.removeAll { elsewhere.contains($0.id) }
                case .detached(let owned):
                    workspace.spaces[index].tabs.removeAll { !owned.contains($0.id) }
                    workspace.spaces[index].folders = []
                }
            }
        }
    }

    struct Source {
        let workspace: Workspace
        let preferences: TabSwitcherPreferences
        let access: UInt64
    }

    final class Choices {
        let ids: [UUID]
        let index: Int
        let preferences: TabSwitcherPreferences

        fileprivate init(_ ring: RecentTabs, preferences: TabSwitcherPreferences) {
            ids = ring.ids
            index = ring.index
            self.preferences = preferences
        }
    }

    private struct Route: Equatable {
        let space: UUID
        let profile: UUID
        let folio: UUID?

        init?(_ id: UUID, in workspace: Workspace) {
            guard let location = workspace.tabLocation(id) else { return nil }
            let owner = workspace.spaces[location.space]
            let tab = owner.tabs[location.tab]
            space = owner.id
            profile = tab.profileID ?? owner.profileID
            folio = tab.folioID
        }
    }

    let windowID: UUID
    weak var listMount: DesktopTabSwitcherTransfer?
    private let read: () -> Source?
    private let platform: Platform
    private let space: UUID
    private let profile: UUID
    private let access: UInt64
    private let routes: [UUID: Route]
    private var cancelled = false
    private var selection: UUID?
    private var ring: RecentTabs
    private(set) var choices: Choices?

    convenience init?(
        owner: DesktopWorkspace, windowID: UUID, platform: Platform,
        ownership: ((UUID) -> Ownership?)? = nil,
        previous: UUID?, loaded: Set<UUID>, backward: Bool
    ) {
        self.init(windowID: windowID, platform: platform, previous: previous, loaded: loaded, backward: backward) {
            [weak owner] in
            guard let owner, !owner.visiting else { return nil }
            let projection = platform == .macOS ? ownership?(windowID) : nil
            guard platform != .macOS || projection != nil else { return nil }
            let child = windowID == owner.primaryWindowID ? nil : windowID
            if let child, owner.commandRevisions(in: child)?.window?.owner !== owner { return nil }
            guard var workspace = owner.commandSnapshot(in: child),
                owner.spaceIsAccessible(workspace.selectedSpaceID)
            else { return nil }
            projection?.project(&workspace)
            return Source(
                workspace: workspace, preferences: (workspace.preferences ?? BrowserPreferences()).tabSwitcher,
                access: owner.protectedAccessRevision)
        }
    }

    convenience init?(
        privateWindow: DesktopPrivateWindow, generation: UUID, platform: Platform,
        previous: UUID?, loaded: Set<UUID>, backward: Bool
    ) {
        self.init(windowID: generation, platform: platform, previous: previous, loaded: loaded, backward: backward) {
            [weak privateWindow] in
            privateWindow?.switcherSource(generation: generation)
        }
    }

    private init?(
        windowID: UUID, platform: Platform, previous: UUID?, loaded: Set<UUID>, backward: Bool,
        read: @escaping () -> Source?
    ) {
        guard let source = read(), let index = source.workspace.spaceIndex(source.workspace.selectedSpaceID)
        else { return nil }
        let current = source.workspace.spaces[index]
        let visible = source.visible(on: platform)
        let selected = current.selectedTabID.flatMap { visible.tabLocation($0) == nil ? nil : $0 }
        let folios = visible.spaces.flatMap(\.tabs).filter { $0.folioID != nil }.map(\.id)
        var ring = RecentTabs.switcher(
            in: visible, selected: selected, previous: previous, preferences: source.preferences,
            openTabIDs: loaded.union(folios))
        guard !ring.ids.isEmpty else { return nil }
        if backward || selected != nil { ring.step(backward: backward) }
        self.windowID = windowID
        self.read = read
        self.platform = platform
        space = current.id
        profile = current.profileID
        access = source.access
        selection = current.selectedTabID
        var routes = [UUID: Route]()
        for id in ring.ids {
            guard let route = Route(id, in: visible), routes.updateValue(route, forKey: id) == nil else { return nil }
        }
        self.routes = routes
        self.ring = ring
        choices = Choices(ring, preferences: source.preferences)
    }

    /// Refresh after a confirmed close. Never admit newcomers into this hold.
    func refresh(_ from: Choices, stepBackward: Bool? = nil, removingClosed id: UUID? = nil) -> Choices? {
        guard let visible = validate(from, closing: id) else { return nil }
        if let id { _ = ring.remove(id) }
        ring.discardMissing(in: visible)
        guard !ring.ids.isEmpty else { return nil }
        if let stepBackward { ring.step(backward: stepBackward) }
        choices = Choices(ring, preferences: from.preferences)
        return choices
    }

    func cancel() {
        cancelled = true
        choices = nil
    }

    /// Only the current hold can lend its authorized labels to the list.
    func list(_ from: Choices) -> [DesktopTabSwitcherTransfer.Row]? {
        guard from.preferences.layout == .list, let visible = validate(from, strict: true),
            let rows = DesktopTabSwitcherTransfer.rows(from, in: visible)
        else { return nil }
        choices = Choices(ring, preferences: from.preferences)
        return rows
    }

    /// Consume before returning an immediate native selection target.
    func finish(
        _ from: Choices, selecting id: UUID? = nil, admitted: Bool,
        matching rows: [DesktopTabSwitcherTransfer.Row]? = nil
    ) -> UUID? {
        guard let visible = validate(from, strict: rows != nil), admitted else { return nil }
        if let rows, DesktopTabSwitcherTransfer.rows(from, in: visible) != rows { return nil }
        return ring.choice(id, in: visible)
    }

    private func validate(_ from: Choices, closing id: UUID? = nil, strict: Bool = false) -> Workspace? {
        guard from === choices else { return nil }
        choices = nil
        guard let source = read(), !cancelled, source.access == access, source.preferences == from.preferences,
            source.workspace.selectedSpaceID == space, let index = source.workspace.spaceIndex(space),
            source.workspace.spaces[index].profileID == profile
        else { return nil }
        let current = source.workspace.spaces[index].selectedTabID
        if current != selection {
            guard !strict, let selected = selection, selected == id || source.workspace.tabLocation(selected) == nil
            else {
                return nil
            }
            selection = current
        }
        let visible = source.visible(on: platform)
        for id in ring.ids {
            if let route = Route(id, in: visible), route != routes[id] { return nil }
        }
        return visible
    }
}

extension DesktopTabSwitcher.Source {
    fileprivate func visible(on platform: DesktopTabSwitcher.Platform) -> Workspace {
        var visible = platform == .windows ? workspace.excludingLocalFolios() : workspace
        if preferences.scope == .currentSpace {
            let current = visible.selectedSpaceID
            visible.spaces.removeAll { $0.id != current }
        }
        return visible
    }
}
