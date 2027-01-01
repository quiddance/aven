import AvenCore
import Foundation

/// One regular pin's Edit Pinned Page form. The host owns the target and any writes.
final class DesktopPinnedURLEditor {
    typealias Scope = DesktopSpaceAccess.Scope
    typealias Source = DesktopSpaceAccess.Source

    enum Effect: Equatable {
        case save(space: UUID, tab: UUID, address: String)
        case cancel
    }

    private struct Authority: Equatable {
        let source: DesktopSpaceAccess.Evidence
        let spaceProfile: UUID
        let explicitProfile: UUID?
        let folder: UUID?
        let saved: String?
        let current: String
    }

    private let editor = DesktopNameEditor<Authority, Effect>()
    private let access: DesktopSpaceAccess
    private let scope: Scope
    private let tab: UUID

    var session: UUID { editor.session }
    var revision: UInt64 { editor.revision }

    init(scope: Scope, macSource: UUID, tab: UUID) {
        self.scope = scope
        self.tab = tab
        access = DesktopSpaceAccess(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        self.scope = scope
        self.tab = tab
        access = DesktopSpaceAccess(owner: owner)
    }

    func retire() { editor.retire() }

    private func read(_ current: Source) -> Workspace? {
        guard !editor.retired, tab != scope.space, tab != session, tab != scope.window,
            let (snapshot, space) = access.regularTarget(current, scope: scope, session: session),
            let pin = space.tabs.first(where: { $0.id == tab }), pin.desktopPinnedAddressFlags != 0,
            !pin.isEssential, pin.folioID == nil
        else {
            retire()
            return nil
        }
        let workspace = snapshot.workspace
        let authority = Authority(
            source: snapshot.evidence, spaceProfile: space.profileID,
            explicitProfile: pin.profileID, folder: pin.folderID,
            saved: pin.pinnedURL?.absoluteString, current: pin.url.absoluteString)
        guard workspace.spaces.lazy.flatMap(\.tabs).filter({ $0.id == self.tab }).prefix(2).count == 1,
            workspace.profiles.contains(where: { $0.id == space.profileID }),
            let profile = workspace.profile(forTab: tab), profile != tab,
            workspace.protectedSpace(forProfile: profile) == nil, snapshot.macGrants?.contains(profile) ?? true,
            access.canManageTab(tab, in: space.id, snapshot: snapshot),
            editor.bind(
                authority, profile: profile, in: workspace, style: snapshot.evidence.style,
                editing: true, initialText: authority.saved ?? authority.current)
        else {
            retire()
            return nil
        }
        return workspace
    }

    func present(_ current: Source, failedSave: Data? = nil) -> Data? {
        guard read(current) != nil else { return nil }
        return editor.present(failedSave: failedSave)
    }

    func isCurrent(_ current: Source) -> Bool {
        read(current) != nil && editor.active
    }

    func validate(revision: UInt64, name: String, current: Source) -> UInt64? {
        guard var copy = read(current) else { return nil }
        return editor.validate(revision: revision, name: name) { draft, _ in
            if case .windows = current.availability, !desktopPinnedAddressValid(draft) { return nil }
            guard copy.editPinnedURL(tab, address: draft), let position = copy.tabLocation(tab),
                let address = copy.spaces[position.space].tabs[position.tab].pinnedURL
            else { return nil }
            return .save(space: scope.space, tab: tab, address: address.absoluteString)
        }
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), let result = editor.resolve(bytes, cancel: .cancel) else { return nil }
        if case .macOS = current.availability { retire() }
        return result
    }
}
