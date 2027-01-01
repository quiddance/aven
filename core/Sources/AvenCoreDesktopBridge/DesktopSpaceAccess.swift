import AvenCore
import Foundation

/// Resample the window on every Space form or menu interaction.
struct DesktopSpaceAccess {
    struct Scope: Equatable {
        let window, space, generation: UUID
    }

    struct Source {
        var scope: Scope
        var admitted: Bool
        var availability: Availability
    }

    enum Availability {
        case macOS(source: UUID, revision: UInt64, workspace: Workspace, isPrivate: Bool, accessible: Set<UUID>)
        case windows
    }

    enum Evidence: Equatable {
        case macOS(revision: UInt64)
        case windows(revision: UInt64, rows: UInt64, context: UInt64, access: UInt64)
        var defaultProfileIcon: String? {
            switch self {
            case .macOS: return "person.crop.circle.fill"
            case .windows: return nil
            }
        }

        var style: String {
            switch self {
            case .macOS: return "mac"
            case .windows: return "windows"
            }
        }
    }

    struct Profiles: Equatable {
        let source: Evidence
        let ids: [UUID]
        let labels: [String]

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.source == rhs.source && lhs.ids == rhs.ids
                && lhs.labels.elementsEqual(rhs.labels) { $0.utf8.elementsEqual($1.utf8) }
        }
    }

    struct Snapshot {
        let workspace: Workspace
        let evidence: Evidence
        let macGrants: Set<UUID>?

        func profileRows(in space: UUID) -> [BrowserMenuRow] {
            workspace.profileMenuRows(inSpace: space).filter { macGrants?.contains($0.id) ?? true }
        }
    }

    private let macSource: UUID?
    private weak var owner: DesktopWorkspace?

    init(macSource: UUID) {
        self.macSource = macSource
    }

    init(owner: DesktopWorkspace) {
        self.owner = owner
        macSource = nil
    }

    func target(_ source: Source, scope: Scope, session: UUID) -> (Snapshot, AvenSpace)? {
        guard source.admitted, source.scope == scope, scope.space != scope.window,
            scope.window != session, scope.space != session,
            let snapshot = read(source.availability, window: scope.window)
        else { return nil }
        let workspace = snapshot.workspace
        let matches = workspace.spaces.filter { $0.id == scope.space }
        guard matches.count == 1, let space = matches.first else { return nil }
        if space.protection == nil {
            var seen: Set<UUID> = [scope.window, scope.space, session]
            guard workspace.profiles.allSatisfy({ seen.insert($0.id).inserted }) else { return nil }
        }
        return (snapshot, space)
    }

    func regularTarget(_ source: Source, scope: Scope, session: UUID) -> (Snapshot, AvenSpace)? {
        guard let (snapshot, space) = target(source, scope: scope, session: session),
            space.protection == nil, snapshot.workspace.protectedSpace(forProfile: space.profileID) == nil,
            snapshot.macGrants?.contains(space.profileID) ?? true
        else { return nil }
        return (snapshot, space)
    }

    func regularTab(_ id: UUID, source: Source, scope: Scope, session: UUID) -> (Snapshot, AvenSpace, AvenTab, UUID)? {
        guard id != scope.space, id != session, id != scope.window,
            let (snapshot, space) = regularTarget(source, scope: scope, session: session),
            let tab = space.tabs.first(where: { $0.id == id }), !tab.isEssential, tab.folioID == nil
        else { return nil }
        let workspace = snapshot.workspace
        guard workspace.spaces.lazy.flatMap(\.tabs).filter({ $0.id == id }).prefix(2).count == 1,
            workspace.profiles.contains(where: { $0.id == space.profileID }),
            let profile = workspace.profile(forTab: id), profile != id,
            workspace.profiles.contains(where: { $0.id == profile }),
            workspace.protectedSpace(forProfile: profile) == nil, snapshot.macGrants?.contains(profile) ?? true,
            canManageTab(id, in: space.id, snapshot: snapshot)
        else { return nil }
        return (snapshot, space, tab, profile)
    }

    private func canManageTab(_ tab: UUID, in space: UUID, snapshot: Snapshot) -> Bool {
        switch snapshot.evidence {
        case .macOS: return true
        case .windows: return owner?.canManageTab(tab, in: space, workspace: snapshot.workspace) == true
        }
    }

    func read(_ availability: Availability, window: UUID, openingProfile: UUID? = nil) -> Snapshot? {
        switch availability {
        case .macOS(let store, let revision, let workspace, let isPrivate, let grants):
            guard store == macSource, !isPrivate else { return nil }
            return Snapshot(workspace: workspace, evidence: .macOS(revision: revision), macGrants: grants)
        case .windows:
            guard let owner, !owner.visiting, owner.spaceAuthentication == nil,
                owner.nextSpaceProfileToken < .max, openingProfile.map(owner.profileIsAccessible) ?? true
            else { return nil }
            let child = window == owner.primaryWindowID ? nil : window
            guard let versions = owner.commandRevisions(in: child),
                child == nil || versions.window?.owner === owner,
                let workspace = owner.rawCommandSnapshot(in: child)
            else { return nil }
            return Snapshot(
                workspace: workspace,
                evidence: .windows(
                    revision: owner.revision, rows: versions.rows, context: versions.context,
                    access: owner.protectedAccessRevision), macGrants: nil)
        }
    }
}
