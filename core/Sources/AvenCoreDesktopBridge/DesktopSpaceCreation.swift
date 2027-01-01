import AvenCore
import Foundation

/// One regular window's New Space form. Profile identities and the Space symbol stay with the host.
final class DesktopSpaceCreation {
    struct Scope: Equatable {
        let window: UUID
        let profile: UUID
        let generation: UUID
    }

    enum Availability {
        case macOS(source: UUID, revision: UInt64, workspace: Workspace, isPrivate: Bool, accessible: Set<UUID>)
        case windows
    }

    struct Source {
        var scope: Scope
        var admitted: Bool
        var availability: Availability
    }

    enum Effect: Equatable {
        case create(name: String, symbol: String, profile: UUID)
        case createWithProfile(name: String, symbol: String, profileName: String, profileIcon: String?)
        case cancel
    }

    private struct Authority: Equatable {
        let source: Evidence
        let ids: [UUID]
        let labels: [String]

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.source == rhs.source && lhs.ids == rhs.ids
                && lhs.labels.elementsEqual(rhs.labels) { $0.utf8.elementsEqual($1.utf8) }
        }
    }

    private enum Evidence: Equatable {
        case macOS(revision: UInt64)
        case windows(revision: UInt64, rows: UInt64, context: UInt64, access: UInt64)
    }

    private let editor = DesktopNameEditor<Authority, Effect>()
    private let scope: Scope
    private let symbol: String
    private let macSource: UUID?
    private weak var owner: DesktopWorkspace?

    var session: UUID { editor.session }
    var revision: UInt64 { editor.revision }

    init(scope: Scope, owner: DesktopWorkspace, symbol: String) {
        self.scope = scope
        self.owner = owner
        self.symbol = symbol
        macSource = nil
    }

    init(scope: Scope, macSource: UUID, symbol: String) {
        self.scope = scope
        self.macSource = macSource
        self.symbol = symbol
    }

    func retire() { editor.retire() }

    private func read(_ source: Source) -> Workspace? {
        guard !editor.retired, source.admitted, source.scope == scope,
            scope.profile != scope.window, scope.profile != session, scope.window != session,
            SpaceSymbols.accepts(symbol), symbol.first?.isWhitespace == false,
            !symbol.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else {
            retire()
            return nil
        }
        let workspace: Workspace
        let evidence: Evidence
        let macGrants: Set<UUID>?
        let style: String
        switch source.availability {
        case .macOS(let store, let revision, let snapshot, let isPrivate, let grants):
            guard store == macSource, !isPrivate else {
                retire()
                return nil
            }
            workspace = snapshot
            macGrants = grants
            evidence = .macOS(revision: revision)
            style = "mac"
        case .windows:
            guard let owner, !owner.visiting, owner.spaceAuthentication == nil,
                owner.nextSpaceProfileToken < .max, owner.profileIsAccessible(scope.profile)
            else {
                retire()
                return nil
            }
            let child = scope.window == owner.primaryWindowID ? nil : scope.window
            guard let versions = owner.commandRevisions(in: child),
                child == nil || versions.window?.owner === owner,
                let snapshot = owner.rawCommandSnapshot(in: child)
            else {
                retire()
                return nil
            }
            workspace = snapshot
            macGrants = nil
            evidence = .windows(
                revision: owner.revision, rows: versions.rows, context: versions.context,
                access: owner.protectedAccessRevision)
            style = "windows"
        }
        // The picker visits only profiles present in this snapshot. Windows grants
        // access to all such regular profiles. Even unlocked protected profiles
        // are ineligible for a new Space, so index them once per snapshot.
        let protected = Set(workspace.spaces.lazy.compactMap { ProtectedSpaceIdentity($0)?.profile })
        guard
            let (ids, labels) = DesktopProfilePicker.choices(
                in: workspace, window: scope.window, session: session,
                accessible: { !protected.contains($0) && (macGrants?.contains($0) ?? true) }),
            let initial = ids.firstIndex(of: scope.profile),
            editor.bind(
                Authority(source: evidence, ids: ids, labels: labels),
                profile: scope.profile, in: workspace, style: style, editing: false,
                profiles: .init(labels: labels, selected: initial))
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

    func validate(revision: UInt64, name: String, selected: Int, newName: String, current: Source) -> UInt64? {
        guard var copy = read(current), let ids = editor.authority?.ids else { return nil }
        return editor.validate(revision: revision, name: name, choice: (selected, newName)) { draft, _ in
            let inline = selected == ids.count
            let profile =
                inline ? AvenProfile(name: newName, icon: macSource == nil ? nil : "person.crop.circle.fill") : nil
            guard
                let created = copy.createSpace(
                    name: draft, symbol: symbol, profileID: inline ? nil : ids[selected], newProfile: profile,
                    isPrivate: false),
                let index = copy.spaceIndex(created.space)
            else { return nil }
            let space = copy.spaces[index]
            if inline {
                guard let added = copy.profiles.last, added.id == created.profile else { return nil }
                return .createWithProfile(
                    name: space.name, symbol: space.symbol, profileName: added.name, profileIcon: added.icon)
            }
            return .create(name: space.name, symbol: space.symbol, profile: created.profile)
        }
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current) else { return nil }
        return editor.resolve(bytes, cancel: .cancel)
    }
}
