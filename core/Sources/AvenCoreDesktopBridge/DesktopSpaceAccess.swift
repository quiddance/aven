import AvenCore
import Foundation

/// Resample the window on every Space form or menu interaction.
struct DesktopSpaceAccess {
    enum Availability {
        case macOS(source: UUID, revision: UInt64, workspace: Workspace, isPrivate: Bool, accessible: Set<UUID>)
        case windows
    }

    enum Evidence: Equatable {
        case macOS(revision: UInt64)
        case windows(revision: UInt64, rows: UInt64, context: UInt64, access: UInt64)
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
