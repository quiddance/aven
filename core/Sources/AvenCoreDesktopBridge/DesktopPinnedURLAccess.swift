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
        guard tab != scope.space, tab != session, tab != scope.window,
            let (snapshot, space) = access.regularTarget(current, scope: scope, session: session),
            let pin = space.tabs.first(where: { $0.id == tab }), pin.desktopPinnedAddressFlags != 0,
            !pin.isEssential, pin.folioID == nil
        else { return nil }
        let workspace = snapshot.workspace
        guard workspace.spaces.lazy.flatMap(\.tabs).filter({ $0.id == self.tab }).prefix(2).count == 1,
            workspace.profiles.contains(where: { $0.id == space.profileID }),
            let profile = workspace.profile(forTab: tab), profile != tab,
            workspace.profiles.contains(where: { $0.id == profile }),
            workspace.protectedSpace(forProfile: profile) == nil, snapshot.macGrants?.contains(profile) ?? true,
            access.canManageTab(tab, in: space.id, snapshot: snapshot)
        else { return nil }
        let authority = Authority(
            source: snapshot.evidence, spaceProfile: space.profileID,
            explicitProfile: pin.profileID, folder: pin.folderID,
            saved: pin.pinnedURL?.absoluteString, current: pin.url.absoluteString)
        return Snapshot(workspace: workspace, authority: authority, profile: profile, pin: pin)
    }
}
