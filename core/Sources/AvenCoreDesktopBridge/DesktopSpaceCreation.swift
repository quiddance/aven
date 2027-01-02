import AvenCore
import Foundation

/// One regular window's New Space form. Profile identities and symbol resolution stay with the host.
final class DesktopSpaceCreation {
    struct Scope: Equatable {
        let window: UUID
        let profile: UUID
        let generation: UUID
    }

    typealias Availability = DesktopSpaceAccess.Availability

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

    private let editor = DesktopNameEditor<DesktopSpaceAccess.Profiles, Effect>()
    private let scope: Scope
    private let symbol: String
    private let icons: Bool
    private let access: DesktopSpaceAccess

    var session: UUID { editor.session }
    var revision: UInt64 { editor.revision }

    init(scope: Scope, owner: DesktopWorkspace, symbol: String, icons: Bool = false) {
        self.scope = scope
        access = DesktopSpaceAccess(owner: owner)
        self.symbol = symbol
        self.icons = icons
    }

    init(scope: Scope, macSource: UUID, symbol: String, icons: Bool = false) {
        self.scope = scope
        access = DesktopSpaceAccess(macSource: macSource)
        self.symbol = symbol
        self.icons = icons
    }

    func retire() { editor.retire() }

    private func read(_ source: Source) -> Workspace? {
        let preset = icons ? SpaceSymbols.presets.firstIndex(where: { $0.symbol == symbol }) : nil
        guard !editor.retired, source.admitted, source.scope == scope,
            scope.profile != scope.window, scope.profile != session, scope.window != session,
            icons ? preset != nil : SpaceSymbols.accepts(symbol), symbol.first?.isWhitespace == false,
            !symbol.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else {
            retire()
            return nil
        }
        guard let snapshot = access.read(source.availability, window: scope.window, openingProfile: scope.profile)
        else {
            retire()
            return nil
        }
        let workspace = snapshot.workspace
        // The picker visits only profiles present in this snapshot. Windows grants
        // access to all such regular profiles. Even unlocked protected profiles
        // are ineligible for a new Space, so index them once per snapshot.
        let protected = Set(workspace.spaces.lazy.compactMap { ProtectedSpaceIdentity($0)?.profile })
        guard
            let (ids, labels) = DesktopProfilePicker.choices(
                in: workspace, window: scope.window, session: session,
                accessible: { !protected.contains($0) && (snapshot.macGrants?.contains($0) ?? true) }),
            let initial = ids.firstIndex(of: scope.profile),
            editor.bind(
                .init(source: snapshot.evidence, ids: ids, labels: labels),
                profile: scope.profile, in: workspace, style: snapshot.evidence.style, editing: false,
                profiles: .init(labels: labels, selected: initial), initialPreset: { _ in preset })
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

    func validate(revision: UInt64, name: String, selected: Int, newName: String, preset: Int? = nil, current: Source)
        -> UInt64?
    {
        guard var copy = read(current), let authority = editor.authority else { return nil }
        let ids = authority.ids
        return editor.validate(revision: revision, name: name, choice: (selected, newName), preset: preset) {
            draft, _ in
            let chosen = preset.map { SpaceSymbols.presets[$0].symbol } ?? symbol
            let inline = selected == ids.count
            let profile =
                inline
                ? AvenProfile(
                    name: newName, icon: authority.source.defaultProfileIcon) : nil
            guard
                let created = copy.createSpace(
                    name: draft, symbol: chosen, profileID: inline ? nil : ids[selected], newProfile: profile,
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
