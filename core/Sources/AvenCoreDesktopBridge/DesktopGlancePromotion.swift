import AvenCore
import Foundation

/// One standalone Glance header. Proposals do not transfer a page or authorize a reload.
final class DesktopGlancePromotion {
    typealias Scope = DesktopSpaceAccess.Scope

    /// The host samples these together, advancing navigation even for a same-URL replacement.
    /// The Space in scope is the primary button destination.
    struct Source {
        var scope: Scope
        var admitted: Bool
        var availability: DesktopSpaceAccess.Availability
        var glance, page, profile: UUID
        var url: URL
        var navigation: UInt64
        var enabled: Bool
    }

    enum Effect: Equatable {
        case adopt(glance: UUID, page: UUID, space: UUID)
        case reload(glance: UUID, page: UUID, space: UUID)
    }

    struct Frame: Encodable {
        struct Row: Encodable {
            let name: String
            let enabled: Bool
        }
        let version = 1
        let session: UUID
        let revision: UInt64
        let style: String
        let enabled: Bool
        let spaces: [Row]
        let current: Int
    }

    private struct Target: Equatable {
        let space: UUID
        let profile: UUID
        let protection: SpaceProtectionSettings?
        let destination: UUID?
        let name: Data
        let effect: Effect?
    }

    private struct Opening: Equatable {
        let evidence: DesktopSpaceAccess.Evidence
        let grants: Set<UUID>?
        let profile: UUID
        let profileName: Data
        let url: URL
        let navigation: UInt64
        let enabled: Bool
        let targets: [Target]
        let current: Int
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private let glance, page: UUID
    private let access: DesktopSpaceAccess
    private weak var owner: DesktopWorkspace?
    private var active: Opening?
    private var retired = false

    init(scope: Scope, macSource: UUID, glance: UUID, page: UUID) {
        self.scope = scope
        self.glance = glance
        self.page = page
        access = .init(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace, glance: UUID, page: UUID) {
        self.scope = scope
        self.glance = glance
        self.page = page
        self.owner = owner
        access = .init(owner: owner)
    }

    func retire() {
        active = nil
        retired = true
    }

    private func proposal(
        _ source: Source, space: AvenSpace, destination: UUID?, grants: Set<UUID>?
    ) -> Effect? {
        guard let destination else { return nil }
        if let grants {
            guard grants.contains(space.profileID), grants.contains(destination) else { return nil }
            switch AuxiliaryBrowsing.promotion(
                sourceProfile: source.profile, destinationProfile: destination, isQuickView: false, isMaximized: true)
            {
            case .adopt: return .adopt(glance: glance, page: page, space: space.id)
            case .reload: return .reload(glance: glance, page: page, space: space.id)
            case .animate: return nil
            }
        }
        guard let owner else { return nil }
        // The Windows target visitor probes adoption on a copy, then checks for a reload plan.
        // A nil preparedURL is strictly prepare-only. No save, consent or publish here.
        var global: UInt64 = 0, rows: UInt64 = 0, navigation: UInt64 = 0
        if let address = try? owner.promoteGlance(
            glance, page: page, profile: source.profile, from: nil, to: space.id, preparedURL: nil,
            workspaceRevision: &global, rowsRevision: &rows, navigationRevision: &navigation),
            address == source.url.absoluteString, navigation == source.navigation
        {
            return .adopt(glance: glance, page: page, space: space.id)
        }
        guard
            let reload = DesktopGlanceReload(
                owner: owner, source: glance, page: page, profile: source.profile, space: space.id),
            reload.target == destination, reload.revision == source.navigation, reload.url == source.url
        else { return nil }
        return .reload(glance: glance, page: page, space: space.id)
    }

    private func read(_ source: Source) -> Opening? {
        let request = DesktopSpaceAccess.Source(
            scope: source.scope, admitted: source.admitted, availability: source.availability)
        guard source.glance == glance, source.page == page, isDesktopPage(source.url),
            let (snapshot, primary) = access.target(request, scope: scope, session: session)
        else { return nil }
        let model: Workspace
        switch snapshot.evidence {
        case .macOS:
            guard snapshot.workspace.selectedSpaceID == primary.id,
                let grants = snapshot.macGrants, grants.contains(source.profile)
            else { return nil }
            let locked = snapshot.workspace.spaces.filter { $0.protection != nil && !grants.contains($0.profileID) }
            model = snapshot.workspace.hidingLockedSpaces(Set(locked.map(\.id)))
        case .windows:
            guard let owner, owner.primaryWindowID == scope.window,
                let live = owner.glances.openContext(for: glance, page: page), live.independent, !live.kind.isQuickView,
                live.window == scope.window, live.profile == source.profile,
                live.navigationRevision == source.navigation,
                live.navigation?.url == source.url, owner.profileIsAccessible(source.profile),
                let presentation = owner.commandSnapshot(in: nil)
            else { return nil }
            model = presentation
        }
        let spaces = model.spaces
        let profiles = Set(model.profiles.map(\.id))
        var seen = Set([session, scope.window, glance, page])
        guard seen.count == 4, model.tabLocation(glance) == nil, profiles.count == model.profiles.count,
            let profile = model.profiles.first(where: { $0.id == source.profile }),
            profiles.isDisjoint(with: seen), (1...256).contains(spaces.count),
            spaces.allSatisfy({
                profiles.contains($0.profileID) && !profiles.contains($0.id) && seen.insert($0.id).inserted
            }),
            let current = spaces.firstIndex(where: { $0.id == primary.id }),
            DesktopCheckedMenu.fits(spaces.map(\.name), fixed: nil, separator: false)
        else { return nil }
        let targets = spaces.map { space in
            let destination = model.auxiliaryDestinationProfile(for: source.url, inSpace: space.id, isPrivate: false)
            return Target(
                space: space.id, profile: space.profileID, protection: space.protection, destination: destination,
                name: Data(space.name.utf8),
                effect: proposal(source, space: space, destination: destination, grants: snapshot.macGrants))
        }
        return Opening(
            evidence: snapshot.evidence, grants: snapshot.macGrants, profile: source.profile,
            profileName: Data(profile.name.utf8), url: source.url,
            navigation: source.navigation, enabled: source.enabled, targets: targets, current: current)
    }

    func present(_ current: Source) -> Data? {
        presentation(current)?.bytes
    }

    /// The badge and destinations must come from the same authorized presentation workspace.
    func presentation(_ current: Source) -> (frame: Frame, profile: String, bytes: Data)? {
        guard !retired, active == nil, let opening = read(current) else {
            retire()
            return nil
        }
        revision = 1
        let frame = Frame(
            session: session, revision: revision, style: opening.evidence.style, enabled: opening.enabled,
            spaces: opening.targets.map {
                .init(name: String(decoding: $0.name, as: UTF8.self), enabled: $0.effect != nil)
            },
            current: opening.current)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 128 * 1024 else {
            retire()
            return nil
        }
        active = opening
        return (frame, String(decoding: opening.profileName, as: UTF8.self), bytes)
    }

    func isCurrent(_ current: Source) -> Bool {
        guard let active, read(current) == active else {
            retire()
            return false
        }
        return true
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard isCurrent(current), let active, active.enabled else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        let index: Int
        if bytes.elementsEqual((prefix + "primary").utf8) {
            index = active.current
        } else if let row = DesktopCheckedMenu.index(bytes, prefix: prefix + "open|"),
            active.targets.indices.contains(row)
        {
            index = row
        } else {
            return nil
        }
        guard let effect = active.targets[index].effect else { return nil }
        retire()
        return effect
    }
}
