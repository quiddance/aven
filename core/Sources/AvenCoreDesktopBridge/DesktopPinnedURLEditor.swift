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

    private let editor = DesktopNameEditor<DesktopPinnedURLAccess.Authority, Effect>()
    private let target: DesktopPinnedURLAccess
    private var handoff: DesktopPinnedURLAccess.MenuOpening?

    var session: UUID { editor.session }
    var revision: UInt64 { editor.revision }

    init(scope: Scope, macSource: UUID, tab: UUID) {
        target = .init(scope: scope, tab: tab, access: .init(macSource: macSource))
    }

    init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        target = .init(scope: scope, tab: tab, access: .init(owner: owner))
    }

    init?(target: DesktopPinnedURLAccess, original: DesktopPinnedURLAccess.MenuOpening, current: Source) {
        self.target = target
        handoff = original
        guard read(current) != nil else { return nil }
    }

    func retire() {
        handoff = nil
        editor.retire()
    }

    private func read(_ current: Source) -> Workspace? {
        guard !editor.retired, let snapshot = target.read(current, session: session),
            handoff == nil || handoff == snapshot.menuOpening,
            editor.bind(
                snapshot.authority, profile: snapshot.profile, in: snapshot.workspace,
                style: snapshot.authority.source.style,
                editing: true, initialText: snapshot.authority.address)
        else {
            retire()
            return nil
        }
        return snapshot.workspace
    }

    func present(_ current: Source, failedSave: Data? = nil) -> Data? {
        guard read(current) != nil else { return nil }
        guard let frame = editor.present(failedSave: failedSave) else { return nil }
        handoff = nil
        return frame
    }

    func isCurrent(_ current: Source) -> Bool {
        read(current) != nil && editor.active
    }

    func validate(revision: UInt64, name: String, current: Source) -> UInt64? {
        guard var copy = read(current) else { return nil }
        return editor.validate(revision: revision, name: name) { draft, _ in
            if case .windows = current.availability, !desktopPinnedAddressValid(draft) { return nil }
            guard copy.editPinnedURL(target.tab, address: draft), let position = copy.tabLocation(target.tab),
                let address = copy.spaces[position.space].tabs[position.tab].pinnedURL
            else { return nil }
            return .save(space: target.scope.space, tab: target.tab, address: address.absoluteString)
        }
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), let result = editor.resolve(bytes, cancel: .cancel) else { return nil }
        if case .macOS = current.availability { retire() }
        return result
    }
}
