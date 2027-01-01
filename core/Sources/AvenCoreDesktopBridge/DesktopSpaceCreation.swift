import AvenCore
import Foundation

/// One regular window's name-only New Space form. The profile and symbol
/// stay with the host. The view can propose a name or cancel, nothing else.
final class DesktopSpaceCreation {
    struct Scope: Equatable {
        let window: UUID
        let profile: UUID
        let generation: UUID
    }

    enum Availability {
        case macOS(source: UUID, revision: UInt64, workspace: Workspace, isPrivate: Bool, accessible: Bool)
        case windows
    }

    struct Source {
        var scope: Scope
        var admitted: Bool
        var availability: Availability
    }

    enum Effect: Equatable {
        case create(name: String, symbol: String, profile: UUID)
        case cancel
    }

    private enum Authority: Equatable {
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
        let authority: Authority
        let style: String
        switch source.availability {
        case .macOS(let store, let revision, let snapshot, let isPrivate, let accessible):
            guard store == macSource, !isPrivate, accessible else {
                retire()
                return nil
            }
            workspace = snapshot
            authority = .macOS(revision: revision)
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
            authority = .windows(
                revision: owner.revision, rows: versions.rows, context: versions.context,
                access: owner.protectedAccessRevision)
            style = "windows"
        }
        guard workspace.protectedSpace(forProfile: scope.profile) == nil,
            editor.bind(authority, profile: scope.profile, in: workspace, style: style, editing: false)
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
        return editor.validate(revision: revision, name: name) { draft, profile in
            guard
                let created = copy.createSpace(
                    name: draft, symbol: symbol, profileID: profile.id, newProfile: nil, isPrivate: false),
                let index = copy.spaceIndex(created.space)
            else { return nil }
            let space = copy.spaces[index]
            return .create(name: space.name, symbol: space.symbol, profile: created.profile)
        }
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current) else { return nil }
        return editor.resolve(bytes, cancel: .cancel)
    }
}
