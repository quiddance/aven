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

    private enum State {
        case initial
        case active(DesktopPinnedURLAccess.MenuOpening)
        case editing(DesktopPinnedURLAccess.MenuOpening)
        case retired
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let target: DesktopPinnedURLAccess
    private var state = State.initial

    init(scope: Scope, macSource: UUID, tab: UUID) {
        target = .init(scope: scope, tab: tab, access: .init(macSource: macSource))
    }

    init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        target = .init(scope: scope, tab: tab, access: .init(owner: owner))
    }

    func retire() { state = .retired }

    /// Transfer once. The same window and Space must present under a new generation.
    func takeEditor(_ current: Source) -> DesktopPinnedURLEditor? {
        guard case .editing(let original) = state else { return nil }
        retire()
        let scope = current.scope
        guard scope.window == target.scope.window, scope.space == target.scope.space,
            scope.generation != target.scope.generation
        else { return nil }
        let next = DesktopPinnedURLAccess(scope: scope, tab: target.tab, access: target.access)
        return DesktopPinnedURLEditor(target: next, original: original, current: current)
    }

    func present(_ current: Source) -> Data? {
        guard case .initial = state, let opening = target.read(current, session: session)?.menuOpening else {
            retire()
            return nil
        }
        revision = 1
        let frame = Frame(session: session, revision: revision, canReplace: opening.canReplace)
        guard let bytes = try? JSONEncoder().encode(frame) else {
            retire()
            return nil
        }
        state = .active(opening)
        return bytes
    }

    func isCurrent(_ current: Source) -> Bool {
        guard case .active(let active) = state, target.read(current, session: session)?.menuOpening == active else {
            retire()
            return false
        }
        return true
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), case .active(let active) = state else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if bytes.elementsEqual((prefix + "edit").utf8) {
            state = .editing(active)
            return .edit(space: target.scope.space, tab: target.tab, address: active.authority.address)
        }
        guard active.canReplace, bytes.elementsEqual((prefix + "replace").utf8) else { return nil }
        retire()
        return .replace(space: target.scope.space, tab: target.tab, address: active.authority.current)
    }
}
