import AvenCore
import Foundation

/// One inactive Set Profile opening. Only the host knows the Space and profile IDs.
final class DesktopSpaceProfileMenu {
    struct Scope: Equatable {
        let window, space, generation: UUID
    }

    typealias Availability = DesktopSpaceAccess.Availability

    struct Source {
        var scope: Scope
        var admitted: Bool
        var availability: Availability
    }

    enum Effect: Equatable {
        case assign(space: UUID, profile: UUID)
        case newProfile(space: UUID)
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let enabled: Bool
        let profiles: [String]
        let selected: Int
    }

    private struct Opening: Equatable {
        let profiles: DesktopSpaceAccess.Profiles
        let selected: Int
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private let access: DesktopSpaceAccess
    private var active: Opening?
    private var retired = false

    init(scope: Scope, macSource: UUID) {
        self.scope = scope
        access = DesktopSpaceAccess(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace) {
        self.scope = scope
        access = DesktopSpaceAccess(owner: owner)
    }

    func retire() {
        retired = true
        active = nil
    }

    private func read(_ source: Source) -> Opening? {
        guard source.admitted, source.scope == scope, scope.space != scope.window,
            scope.window != session, scope.space != session,
            let snapshot = access.read(source.availability, window: scope.window)
        else { return nil }
        let workspace = snapshot.workspace
        let matches = workspace.spaces.filter { $0.id == scope.space }
        guard matches.count == 1, let space = matches.first else { return nil }
        if space.protection != nil {
            return Opening(profiles: .init(source: snapshot.evidence, ids: [], labels: []), selected: 0)
        }
        var seen: Set<UUID> = [scope.window, scope.space, session]
        guard workspace.profiles.allSatisfy({ seen.insert($0.id).inserted }) else { return nil }

        let rows = workspace.profileMenuRows(inSpace: scope.space).filter {
            snapshot.macGrants?.contains($0.id) ?? true
        }
        guard rows.count <= 254, let selected = rows.firstIndex(where: \.selected) else { return nil }
        // Eidos encodes a count, five words per record, labels and eight envelope bytes.
        // Reserve the separator and New Profile action before admitting profile labels.
        var bytes = 4 + 20 * (rows.count + 2) + "New Profile…".utf8.count + 8
        for row in rows {
            let label = row.title
            guard label.utf8.count <= 256, DesktopProfilePicker.validLabel(label),
                !label.unicodeScalars.contains(where: { $0 == "\u{2028}" || $0 == "\u{2029}" })
            else { return nil }
            bytes += label.utf8.count
        }
        guard bytes <= 65536 else { return nil }
        return Opening(
            profiles: .init(source: snapshot.evidence, ids: rows.map(\.id), labels: rows.map(\.title)),
            selected: selected)
    }

    func present(_ current: Source) -> Data? {
        guard !retired, active == nil, let opening = read(current) else {
            retire()
            return nil
        }
        revision = 1
        let frame = Frame(
            session: session, revision: revision, enabled: !opening.profiles.ids.isEmpty,
            profiles: opening.profiles.labels, selected: opening.selected)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 128 * 1024 else {
            retire()
            return nil
        }
        active = opening
        return data
    }

    func isCurrent(_ current: Source) -> Bool {
        guard let active, read(current) == active else {
            retire()
            return false
        }
        return true
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), let active, !active.profiles.ids.isEmpty else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if bytes.elementsEqual((prefix + "new").utf8) {
            retire()
            return .newProfile(space: scope.space)
        }
        let assign = (prefix + "assign|").utf8
        guard bytes.count <= assign.count + 3, bytes.starts(with: assign),
            let index = Int(String(decoding: bytes.dropFirst(assign.count), as: UTF8.self)),
            active.profiles.ids.indices.contains(index), bytes.dropFirst(assign.count).elementsEqual(String(index).utf8)
        else { return nil }
        retire()
        guard index != active.selected else { return nil }
        return .assign(space: scope.space, profile: active.profiles.ids[index])
    }
}
