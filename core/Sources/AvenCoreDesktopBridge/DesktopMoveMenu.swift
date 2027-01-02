import AvenCore
import Foundation

/// A single Move to opening. No pending transfer, unload or selection is created here.
final class DesktopMoveMenu {
    typealias Scope = DesktopSpaceAccess.Scope
    typealias Source = DesktopSpaceAccess.Source

    enum Effect: Equatable {
        case move(space: UUID, tab: UUID, destination: UUID)
        case newSpace(space: UUID, tab: UUID)
    }

    struct Frame: Encodable, Equatable {
        struct Row: Encodable, Equatable {
            let name: String
            let enabled: Bool
        }

        let version = 1
        let session: UUID
        let revision: UInt64
        let spaces: [Row]
        let current: Int
    }

    private struct Target: Equatable {
        let id: UUID
        let profile: UUID
        let protection: SpaceProtectionSettings?
        let name: String
        let enabled: Bool
        let accepts: Bool

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.profile == rhs.profile && lhs.protection == rhs.protection
                && lhs.name.utf8.elementsEqual(rhs.name.utf8) && lhs.enabled == rhs.enabled
                && lhs.accepts == rhs.accepts
        }
    }

    private struct Opening: Equatable {
        let evidence: DesktopSpaceAccess.Evidence
        let grants: Set<UUID>?
        let row: AvenTab
        let effective: UUID
        let targets: [Target]
        let current: Int
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private let tab: UUID
    private let access: DesktopSpaceAccess
    private weak var owner: DesktopWorkspace?
    private var active: Opening?
    private(set) var retired = false

    init(scope: Scope, macSource: UUID, tab: UUID) {
        self.scope = scope
        self.tab = tab
        access = .init(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        self.scope = scope
        self.tab = tab
        self.owner = owner
        access = .init(owner: owner)
    }

    func retire() {
        active = nil
        retired = true
    }

    private func accepts(_ destination: AvenSpace, in snapshot: DesktopSpaceAccess.Snapshot) -> Bool {
        guard destination.id != scope.space else { return false }
        switch snapshot.evidence {
        case .macOS:
            guard snapshot.macGrants?.contains(destination.profileID) == true else { return false }
            let transfer = TabTransfer(
                tabID: tab, destinationID: destination.id, placement: nil, before: nil, activate: false)
            guard case .ready = transfer.decide(in: snapshot.workspace, isPrivate: false, hasLivePage: false)
            else { return false }
            return true
        case .windows:
            guard let owner else { return false }
            // The manager's token-free preview checks access and page identity without staging a plan.
            let window = scope.window == owner.primaryWindowID ? nil : scope.window
            return
                (try? owner.prepareSpaceChange(
                    in: window, operation: .checkTransfer, space: scope.space, name: "", method: nil,
                    target: destination.id, moving: tab)) != nil
        }
    }

    private func read(_ source: Source, enclosing: [String] = [], enclosingSeparator: Bool = false) -> Opening? {
        guard
            let (snapshot, space, row, effective) = access.regularTab(
                tab, source: source, scope: scope, session: session),
            row.folderID == nil, space.split(containing: tab) == nil
        else { return nil }
        let mac: Bool
        switch snapshot.evidence {
        case .macOS:
            guard !row.isSharedEssential, row.liveItem == nil else { return nil }
            mac = true
        case .windows:
            guard row.canMoveDesktopTab else { return nil }
            mac = false
        }
        let spaces = snapshot.workspace.spaces
        guard (1...254).contains(spaces.count),
            DesktopCheckedMenu.fits(
                enclosing + spaces.map(\.name), fixed: "New Space…", separator: true,
                enclosingSeparator: enclosingSeparator),
            let current = spaces.firstIndex(where: { $0.id == scope.space })
        else { return nil }
        let profiles = Set(snapshot.workspace.profiles.map(\.id))
        var seen = profiles.union([session, scope.window, tab])
        guard spaces.allSatisfy({ profiles.contains($0.profileID) && seen.insert($0.id).inserted }) else { return nil }
        let targets = spaces.map { destination in
            let allowed = accepts(destination, in: snapshot)
            // Mac leaves every button enabled, even when the store will decline the move.
            return Target(
                id: destination.id, profile: destination.profileID, protection: destination.protection,
                name: destination.name, enabled: mac || allowed, accepts: allowed)
        }
        return Opening(
            evidence: snapshot.evidence, grants: snapshot.macGrants, row: row,
            effective: effective, targets: targets, current: current)
    }

    func present(_ current: Source) -> Data? {
        presentation(current, enclosing: [])?.bytes
    }

    /// Count the enclosing menu and this submenu in a single Eidos menu envelope.
    func presentation(_ current: Source, enclosing: [String], enclosingSeparator: Bool = false) -> (
        frame: Frame, bytes: Data
    )? {
        guard !retired, active == nil,
            let opening = read(current, enclosing: enclosing, enclosingSeparator: enclosingSeparator)
        else {
            retire()
            return nil
        }
        revision = 1
        let frame = Frame(
            session: session, revision: revision,
            spaces: opening.targets.map { .init(name: $0.name, enabled: $0.enabled) }, current: opening.current)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 128 * 1024 else {
            retire()
            return nil
        }
        active = opening
        return (frame, bytes)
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
        if bytes.elementsEqual((prefix + "new").utf8) {
            retire()
            return .newSpace(space: scope.space, tab: tab)
        }
        guard let index = DesktopCheckedMenu.index(bytes, prefix: prefix + "move|"),
            active.targets.indices.contains(index), active.targets[index].enabled
        else { return nil }
        retire()
        let target = active.targets[index]
        guard target.accepts else { return nil }
        return .move(space: scope.space, tab: tab, destination: target.id)
    }
}
