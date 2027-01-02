import AvenCore
import Foundation

extension DesktopTabMenu {
    /// Prepared Windows placement tickets. Missing or zero means the host omitted that action.
    /// The host resamples these for this row only. They never cross the presentation boundary.
    struct Placement: Equatable {
        let pin, essential: UInt64
        let folders: [UUID: UInt64]
    }

    struct FolderFrame: Encodable, Equatable {
        let style: String
        let labels: [String]
    }

    struct Folder: Equatable {
        let id: UUID
        let path: [UUID]
        let label: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.path == rhs.path && lhs.label.utf8.elementsEqual(rhs.label.utf8)
        }
    }

    struct Destinations {
        let pin: Bool
        let essential: Bool
        let folders: [Folder]

        init?(space: AvenSpace, tab: UUID, workspace: Workspace, pin: Bool, folders: Bool) {
            func accepts(_ placement: TabPlacement) -> Bool {
                let request = TabTransfer(
                    tabID: tab, destinationID: space.id, placement: placement, before: nil, activate: false)
                guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
                else { return false }
                return !plan.replacesIdentity && !plan.movesBetweenSpaces
            }
            guard !pin || accepts(.pins) else { return nil }
            self.pin = pin
            essential = false
            if folders {
                guard let choices = Self.choices(in: space, tickets: nil),
                    choices.allSatisfy({ accepts(.folder($0.id)) })
                else { return nil }
                self.folders = choices
            } else {
                self.folders = []
            }
        }

        init?(
            space: AvenSpace, tab: UUID, owner: DesktopWorkspace, child: UUID?, profile: UUID,
            standalone: UInt64?, placement: Placement?
        ) {
            func accepts(_ action: Action, folder: String = "") -> Bool {
                (try? owner.placeRegularTab(
                    in: child, expectedSpace: space.id, tab: tab, sourceProfile: profile,
                    action: action.rawValue, folder: folder, commit: false)) != nil
            }
            guard standalone == nil || placement == nil else { return nil }
            pin = (placement?.pin ?? standalone ?? 0) != 0 && accepts(.pinTab)
            essential = (placement?.essential ?? 0) != 0 && accepts(.makeEssential)
            guard let placement else {
                folders = []
                return
            }
            let issued = ([placement.pin, placement.essential] + placement.folders.values).filter { $0 != 0 }
            guard Set(issued).count == issued.count,
                let choices = Self.choices(in: space, tickets: placement.folders)
            else { return nil }
            folders = choices.filter { accepts(.moveTabToFolder, folder: $0.id.uuidString) }
        }

        // Both hosts enumerate non-live folders in model order, including collapsed descendants.
        private static func choices(in space: AvenSpace, tickets: [UUID: UInt64]?) -> [Folder]? {
            let tree = FolderTree(pathsIn: space)
            guard tree.folders.count == space.folders.count else { return nil }
            var choices: [Folder] = []
            for folder in space.folders where folder.live == nil {
                if let tickets, (tickets[folder.id] ?? 0) == 0 { continue }
                guard choices.count < 256, let path = tree.path(to: folder.id) else { return nil }
                choices.append(Folder(id: folder.id, path: path.map(\.id), label: tree.label(folder.id)))
            }
            if let tickets, choices.count != tickets.values.filter({ $0 != 0 }).count { return nil }
            return choices
        }
    }
}
