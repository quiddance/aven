import AvenCore
import Foundation

/// Single-use Edit Pinned Page menu. Only the replace capability crosses the view boundary.
final class DesktopPinnedURLMenu {
    typealias Scope = DesktopSpaceAccess.Scope
    typealias Source = DesktopSpaceAccess.Source

    enum Effect: Equatable {
        case edit(space: UUID, tab: UUID, address: String)
        case replace(space: UUID, tab: UUID, address: String)
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let canReplace: Bool
    }

    private struct Opening: Equatable {
        let authority: DesktopPinnedURLAccess.Authority
        let canReplace: Bool
        let pending: Bool
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let target: DesktopPinnedURLAccess
    private var active: Opening?
    private var retired = false

    init(scope: Scope, macSource: UUID, tab: UUID) {
        target = .init(scope: scope, tab: tab, access: .init(macSource: macSource))
    }

    init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        target = .init(scope: scope, tab: tab, access: .init(owner: owner))
    }

    func retire() {
        active = nil
        retired = true
    }

    private func read(_ current: Source) -> Opening? {
        guard let snapshot = target.read(current, session: session) else { return nil }
        let pin = snapshot.pin
        let replace: Bool
        switch snapshot.authority.source {
        case .macOS: replace = pin.canReplacePinnedURL
        case .windows: replace = pin.canReplaceDesktopPinnedAddress
        }
        return Opening(authority: snapshot.authority, canReplace: replace, pending: pin.pendingWebNavigation == true)
    }

    func present(_ current: Source) -> Data? {
        guard !retired, active == nil, let opening = read(current) else {
            retire()
            return nil
        }
        revision = 1
        let frame = Frame(session: session, revision: revision, canReplace: opening.canReplace)
        guard let bytes = try? JSONEncoder().encode(frame) else {
            retire()
            return nil
        }
        active = opening
        return bytes
    }

    func isCurrent(_ current: Source) -> Bool {
        guard let active, read(current) == active else {
            retire()
            return false
        }
        return true
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), let active else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if bytes.elementsEqual((prefix + "edit").utf8) {
            retire()
            return .edit(space: target.scope.space, tab: target.tab, address: active.authority.address)
        }
        guard active.canReplace, bytes.elementsEqual((prefix + "replace").utf8) else { return nil }
        retire()
        return .replace(space: target.scope.space, tab: target.tab, address: active.authority.current)
    }
}
