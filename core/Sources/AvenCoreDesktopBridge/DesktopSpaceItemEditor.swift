import AvenCore
import Foundation

/// A regular Space's assigned-profile or root-folder form. The host fixes
/// the operation and target before mounting the shared name editor.
final class DesktopSpaceItemEditor {
    typealias Scope = DesktopSpaceAccess.Scope
    typealias Source = DesktopSpaceAccess.Source

    enum Kind { case assignedProfile, folder }

    enum Effect: Equatable {
        case assignedProfile(space: UUID, name: String, icon: String?)
        case folder(space: UUID, name: String)
        case cancel
    }

    private let editor = DesktopNameEditor<DesktopSpaceAccess.Evidence, Effect>()
    private let access: DesktopSpaceAccess
    private let scope: Scope
    private let kind: Kind

    var session: UUID { editor.session }
    var revision: UInt64 { editor.revision }

    init(scope: Scope, macSource: UUID, kind: Kind) {
        self.scope = scope
        self.kind = kind
        access = DesktopSpaceAccess(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace, kind: Kind) {
        self.scope = scope
        self.kind = kind
        access = DesktopSpaceAccess(owner: owner)
    }

    func retire() { editor.retire() }

    private func read(_ current: Source) -> Workspace? {
        guard !editor.retired,
            let (snapshot, space) = access.target(current, scope: scope, session: session),
            space.protection == nil, snapshot.workspace.protectedSpace(forProfile: space.profileID) == nil,
            snapshot.macGrants?.contains(space.profileID) ?? true,
            editor.bind(
                snapshot.evidence, profile: space.profileID, in: snapshot.workspace,
                style: snapshot.evidence.style, editing: false)
        else {
            retire()
            return nil
        }
        return snapshot.workspace
    }

    func present(_ current: Source, failedSave: Data? = nil) -> Data? {
        guard read(current) != nil else { return nil }
        return editor.present(failedSave: failedSave)
    }

    func isCurrent(_ current: Source) -> Bool {
        read(current) != nil && editor.active
    }

    func validate(revision: UInt64, name: String, current: Source) -> UInt64? {
        guard var copy = read(current), let authority = editor.authority else { return nil }
        return editor.validate(revision: revision, name: name) { draft, _ in
            switch kind {
            case .assignedProfile:
                guard
                    let profile = copy.addProfile(
                        name: draft, icon: authority.defaultProfileIcon,
                        isPrivate: false, spaceID: scope.space)
                else { return nil }
                return .assignedProfile(space: scope.space, name: profile.name, icon: profile.icon)
            case .folder:
                guard copy.addFolder(name: draft, inSpace: scope.space, isPrivate: false),
                    let index = copy.spaceIndex(scope.space), let folder = copy.spaces[index].folders.last
                else { return nil }
                return .folder(space: scope.space, name: folder.name)
            }
        }
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), let result = editor.resolve(bytes, cancel: .cancel) else { return nil }
        // Mac closes the form immediately. Only Windows can restore a failed submission.
        if case .macOS = current.availability { retire() }
        return result
    }
}
