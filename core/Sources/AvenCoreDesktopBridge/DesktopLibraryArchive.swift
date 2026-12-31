import AvenCore
import Foundation

/// Inactive projection for a regular Library presentation.
struct DesktopLibraryArchive {
    enum Profiles { case selected, allEligible }

    struct Scope: Equatable {
        let window: UUID
        let space: UUID
        let profile: UUID
        let isPrivate: Bool
        /// Fresh for each Library presentation or search replacement.
        let presentation: UUID
        var profiles: Profiles = .selected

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

    private struct Target: Equatable {
        let profile: UUID
        let tab: UUID
    }

    let rows: [Row]
    private let targets: [UUID: Target]
    private let workspaceRevision: UInt64?
    private let scope: Scope
    private let selectedTab: UUID?
    private let revision: UInt64
    private let accessRevision: UInt64

    init?(
        workspace: Workspace, scope: Scope, query: String, revision: UInt64, accessRevision: UInt64,
        workspaceRevision: UInt64? = nil
    ) {
        guard let space = scope.selectedSpace(in: workspace) else { return nil }

        let protectedSpaces = Set(workspace.spaces.filter { $0.protection != nil }.map(\.id))
        let workspace = scope.profiles == .allEligible ? workspace.hidingLockedSpaces(protectedSpaces) : workspace
        let archive = workspace.archivedTabs ?? []
        let candidates: [ArchivedTab]
        switch scope.profiles {
        case .selected:
            // Keep the existing single-profile ambiguity check before filtering.
            guard Set(archive.map(\.id)).count == archive.count else { return nil }
            candidates = archive.filter { $0.profileID == scope.profile && !protectedSpaces.contains($0.spaceID) }
        case .allEligible:
            let profiles = workspace.profilesAvailable(toSpace: space.id).map(\.id)
            let eligible = Set(profiles)
            guard eligible.count == profiles.count else { return nil }
            candidates = archive.filter { record in
                eligible.contains(record.profileID) && !protectedSpaces.contains(record.spaceID)
                    && (record.tab.profileID == nil || record.tab.profileID == record.profileID)
            }
        }
        var scoped = workspace
        var enabled = [UUID: Target]()
        let records = workspace.withArchiveRestoreStatus { statusFor in
            candidates.filter { item in
                guard !item.tab.pinned, item.tab.folioID == nil else { return false }
                let status = statusFor(item)
                guard status != .invalid, item.tab.url.user == nil, item.tab.url.password == nil,
                    !item.tab.url.isFileURL, item.tab.url.scheme?.lowercased() != "view-source",
                    NavigationInput.isAllowed(item.tab.url)
                else { return false }
                if status == .ok { enabled[item.id] = Target(profile: item.profileID, tab: item.tab.id) }
                return true
            }
        }
        if scope.profiles == .allEligible {
            guard Set(records.map(\.id)).count == records.count,
                Set(records.map(\.tab.id)).count == records.count
            else { return nil }
        }
        scoped.archivedTabs = records
        rows = scoped.archiveMatches(query).map { item in
            Row(
                id: item.id, title: item.tab.displayTitle, host: item.tab.url.host ?? "", closedAt: item.closedAt,
                enabled: enabled[item.id] != nil)
        }
        targets = enabled
        self.workspaceRevision = workspaceRevision
        self.scope = scope
        self.selectedTab = space.selectedTabID
        self.revision = revision
        self.accessRevision = accessRevision
    }

    /// Compare with a freshly projected view, including owner revisions for changes invisible in the row.
    func validate(_ id: UUID, against current: Self, rawWorkspace: Workspace? = nil) -> Restore? {
        guard scope == current.scope, selectedTab == current.selectedTab,
            revision == current.revision, accessRevision == current.accessRevision,
            workspaceRevision == current.workspaceRevision,
            let target = targets[id], target == current.targets[id],
            let row = rows.first(where: { $0.id == id }), row.enabled, current.rows.contains(row)
        else { return nil }
        if rawWorkspace != nil || scope.profiles == .allEligible {
            // Restoration removes by record ID and rekeys navigation by the original tab ID.
            // Check identities only, without letting hidden collisions change the list.
            guard let rawWorkspace, let archive = rawWorkspace.archivedTabs,
                rawWorkspace.tabLocation(target.tab) == nil
            else { return nil }
            let matches = archive.lazy.filter { $0.id == id || $0.tab.id == target.tab }.prefix(2)
            guard matches.count == 1, let item = matches.first, item.id == id,
                item.tab.id == target.tab, item.profileID == target.profile
            else { return nil }
        }
        return Restore(window: scope.window, profile: target.profile, record: id)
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
                accessRevision: protectedAccessRevision,
                // Child command rows only track the selected and Space profiles.
                workspaceRevision: scope.profiles == .allEligible ? revision : nil)
        }
        return result
    }

    /// Resolve only the selected IDs. No persistence, profile loading or native navigation.
    func libraryArchiveRestore(
        _ id: UUID, from displayed: DesktopLibraryArchive, in scope: DesktopLibraryArchive.Scope, query: String
    ) -> DesktopLibraryArchive.Restore? {
        guard let current = libraryArchive(in: scope, query: query) else { return nil }
        let child = scope.window == primaryWindowID ? nil : scope.window
        guard let raw = rawCommandSnapshot(in: child) else { return nil }
        return displayed.validate(id, against: current, rawWorkspace: raw)
    }
}
