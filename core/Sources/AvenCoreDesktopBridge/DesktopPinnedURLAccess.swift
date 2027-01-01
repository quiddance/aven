import AvenCore
import Foundation

/// One addressed pin. Resolve from a fresh window snapshot before every menu or editor operation.
struct DesktopPinnedURLAccess {
    struct Authority: Equatable {
        let source: DesktopSpaceAccess.Evidence
        let spaceProfile: UUID
        let explicitProfile: UUID?
        let folder: UUID?
        let saved: String?
        let current: String

        var address: String { saved ?? current }
    }

    struct MenuOpening: Equatable {
        let authority: Authority
        let canReplace: Bool
        let pending: Bool
    }

    struct Snapshot {
        let workspace: Workspace
        let authority: Authority
        let profile: UUID
        let pin: AvenTab

        var menuOpening: MenuOpening {
            let replace: Bool
            switch authority.source {
            case .macOS: replace = pin.canReplacePinnedURL
            case .windows: replace = pin.canReplaceDesktopPinnedAddress
            }
            return MenuOpening(authority: authority, canReplace: replace, pending: pin.pendingWebNavigation == true)
        }
    }

    let scope: DesktopSpaceAccess.Scope
    let tab: UUID
    let access: DesktopSpaceAccess

    func read(_ current: DesktopSpaceAccess.Source, session: UUID) -> Snapshot? {
        guard
            let (snapshot, space, pin, profile) = access.regularTab(
                tab, source: current, scope: scope, session: session),
            pin.desktopPinnedAddressFlags != 0
        else { return nil }
        let authority = Authority(
            source: snapshot.evidence, spaceProfile: space.profileID,
            explicitProfile: pin.profileID, folder: pin.folderID,
            saved: pin.pinnedURL?.absoluteString, current: pin.url.absoluteString)
        return Snapshot(workspace: snapshot.workspace, authority: authority, profile: profile, pin: pin)
    }
}
