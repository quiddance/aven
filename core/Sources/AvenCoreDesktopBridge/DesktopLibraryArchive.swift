import AvenCore
import Foundation

/// Inactive, selected-profile projection for a regular Library presentation.
struct DesktopLibraryArchive {
    struct Scope: Equatable {
        let window: UUID
        let space: UUID
        let profile: UUID
        let isPrivate: Bool
        /// Fresh for each Library presentation or search replacement.
        let presentation: UUID

        func selectedSpace(in workspace: Workspace) -> AvenSpace? {
            guard !isPrivate, workspace.selectedSpaceID == self.space,
                let index = workspace.spaceIndex(self.space)
            else { return nil }
            let space = workspace.spaces[index]
            guard space.protection == nil, workspace.canUseProfile(space.profileID, inSpace: space.id),
                workspace.canUseProfile(profile, inSpace: space.id)
            else { return nil }
            if let tab = space.selectedTabID {
                guard workspace.tabLocation(tab)?.space == index, workspace.profile(forTab: tab) == profile else {
                    return nil
                }
            } else if space.profileID != profile {
                return nil
            }
            return space
        }
    }

    struct Row: Equatable {
        let id: UUID
        let title: String
        let host: String
        let closedAt: Date
        let enabled: Bool
    }

    struct Restore: Equatable {
        let window: UUID
        let profile: UUID
        let record: UUID
    }

    let rows: [Row]
    private let scope: Scope
    private let selectedTab: UUID?
    private let revision: UInt64
    private let accessRevision: UInt64

    init?(
        workspace: Workspace, scope: Scope, query: String, revision: UInt64, accessRevision: UInt64
    ) {
        guard let space = scope.selectedSpace(in: workspace) else { return nil }

        // A restore resolves by record ID across the workspace. Never disambiguate it by search or profile.
        let archive = workspace.archivedTabs ?? []
        guard Set(archive.map(\.id)).count == archive.count else { return nil }
        let protectedSpaces = Set(workspace.spaces.filter { $0.protection != nil }.map(\.id))
        var scoped = workspace
        var enabled = Set<UUID>()
        scoped.archivedTabs = archive.filter { item in
            guard item.profileID == scope.profile, !protectedSpaces.contains(item.spaceID),
                !item.tab.pinned, item.tab.folioID == nil
            else { return false }
            let status = workspace.archiveRestoreStatus(item)
            guard status != .invalid, item.tab.url.user == nil, item.tab.url.password == nil,
                !item.tab.url.isFileURL, item.tab.url.scheme?.lowercased() != "view-source",
                NavigationInput.isAllowed(item.tab.url)
            else { return false }
            if status == .ok { enabled.insert(item.id) }
            return true
        }
        rows = scoped.archiveMatches(query).map { item in
            Row(
                id: item.id, title: item.tab.displayTitle, host: item.tab.url.host ?? "", closedAt: item.closedAt,
                enabled: enabled.contains(item.id))
        }
        self.scope = scope
        self.selectedTab = space.selectedTabID
        self.revision = revision
        self.accessRevision = accessRevision
    }

    /// Compare with a freshly projected view, including owner revisions for changes invisible in the row.
    func validate(_ id: UUID, against current: Self) -> Restore? {
        guard scope == current.scope, selectedTab == current.selectedTab,
            revision == current.revision, accessRevision == current.accessRevision,
            let row = rows.first(where: { $0.id == id }), row.enabled, current.rows.contains(row)
        else { return nil }
        return Restore(window: scope.window, profile: scope.profile, record: id)
    }
}

extension DesktopWorkspace {
    /// Synchronous owner-loop read. Never fall back to the primary window for unknown children.
    func libraryArchive(in scope: DesktopLibraryArchive.Scope, query: String) -> DesktopLibraryArchive? {
        guard !scope.isPrivate else { return nil }
        let child = scope.window == primaryWindowID ? nil : scope.window
        guard let state = commandRevisions(in: child), child == nil || state.window?.owner === self else { return nil }
        var result: DesktopLibraryArchive?
        visitSnapshot(in: child) { workspace in
            result = DesktopLibraryArchive(
                workspace: workspace, scope: scope, query: query, revision: state.rows,
                accessRevision: protectedAccessRevision)
        }
        return result
    }

    /// Resolve only the selected IDs. No persistence, profile loading or native navigation.
    func libraryArchiveRestore(
        _ id: UUID, from displayed: DesktopLibraryArchive, in scope: DesktopLibraryArchive.Scope, query: String
    ) -> DesktopLibraryArchive.Restore? {
        guard let current = libraryArchive(in: scope, query: query) else { return nil }
        return displayed.validate(id, against: current)
    }
}
