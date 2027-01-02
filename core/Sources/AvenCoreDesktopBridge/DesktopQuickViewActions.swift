import AvenCore
import Foundation

/// One synthetic delivery for a regular selected tab's web preview. No close or transfer is staged.
final class DesktopQuickViewActions {
    typealias Scope = DesktopSpaceAccess.Scope

    enum Host {
        case macOS(
            lifecycle: AuxiliarySessions<ObjectIdentifier>, networkSpace: UUID, visible: [UUID],
            shortcut: String?, escape: Bool, highlighted: Bool)
        case windows(bound: Bool, ready: Bool)
    }

    /// Sample these together. Admission requires a live unlocked page, no prompt and no
    /// closing or promotion. Rotate generation on readmission and document on every commit.
    struct Source {
        var workspace: DesktopSpaceAccess.Source
        var preview, page, source, profile: UUID
        var url: URL
        var document: UUID
        var interactive: Bool
        var host: Host
    }

    enum Effect: Equatable {
        case close(preview: UUID, page: UUID)
        case maximize(preview: UUID, page: UUID, space: UUID)
        case split(preview: UUID, page: UUID, source: UUID)
    }

    private enum Maximize: String, Encodable { case hidden, disabled, enabled }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let style: String
        let interactive: Bool
        let closeHint: String
        let maximize: Maximize
        let split: Bool
        let highlighted: Bool
    }

    private struct Opening: Equatable {
        let evidence: DesktopSpaceAccess.Evidence
        let grants: Set<UUID>?
        let source: AvenTab
        let profile, document: UUID
        let url: URL
        let destination, destinationProfile: UUID?
        let frame: Frame
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private let preview, page: UUID
    private let access: DesktopSpaceAccess
    private weak var owner: DesktopWorkspace?
    private weak var lifecycle: AuxiliarySessions<ObjectIdentifier>?
    private var active: Opening?
    private var retired = false

    init(scope: Scope, macSource: UUID, preview: UUID, page: UUID) {
        self.scope = scope
        self.preview = preview
        self.page = page
        access = .init(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace, preview: UUID, page: UUID) {
        self.scope = scope
        self.preview = preview
        self.page = page
        self.owner = owner
        access = .init(owner: owner)
    }

    func retire() {
        retired = true
        active = nil
    }

    private func read(_ current: Source) -> Opening? {
        guard !retired, current.preview == preview, current.page == page, isDesktopPage(current.url),
            Set([preview, page, session, scope.window, scope.space, current.source, current.profile]).count == 7,
            let (snapshot, space) = access.regularTarget(current.workspace, scope: scope, session: session)
        else { return nil }
        let model = snapshot.workspace
        guard model.selectedSpaceID == scope.space, space.selectedTabID == current.source,
            space.visibleTabIDs.contains(current.source),
            let source = space.tabs.first(where: { $0.id == current.source }),
            model.tabLocation(preview) == nil, let origin = model.profile(forTab: source.id),
            model.canUseProfile(origin, inSpace: space.id), model.canUseProfile(current.profile, inSpace: space.id)
        else { return nil }

        let record = GlanceRecord(url: current.url, title: "", profileID: current.profile)
        let target = model.maximizeDestination(for: record, isPrivate: false)
        let destinationProfile = target.flatMap {
            model.auxiliaryDestinationProfile(for: current.url, inSpace: $0.id, isPrivate: false)
        }
        if let target {
            guard let destinationProfile, target.protection == nil,
                model.spaces.filter({ $0.id == target.id }).count == 1
            else { return nil }
            if let grants = snapshot.macGrants {
                guard grants.contains(target.profileID), grants.contains(destinationProfile) else { return nil }
            } else {
                guard let owner, owner.spaceIsAccessible(target.id), owner.profileIsAccessible(destinationProfile)
                else { return nil }
            }
        }
        let maximize: Maximize
        var split = false
        var highlighted = false
        var hint = "Close Quick View"
        switch (snapshot.evidence, current.host) {
        case (.macOS, .macOS(let sessions, let network, let visible, let shortcut, let escape, let highlight)):
            guard let grants = snapshot.macGrants, grants.contains(origin), grants.contains(current.profile),
                sessions.quickViewID == preview, sessions.owner(of: preview) == source.id,
                !sessions.isClosing(preview), active == nil || lifecycle === sessions,
                !highlight || current.interactive
            else { return nil }
            highlighted = highlight
            if highlight && escape {
                hint = "Press Escape again to close Quick View"
            } else if let shortcut {
                hint += " (\(shortcut))"
            }
            maximize = target == nil ? .hidden : .enabled
            split =
                current.interactive && network == space.id && visible == space.visibleTabIDs
                && model.canSplitQuickView(
                    from: source.id, url: current.url, profile: current.profile, isPrivate: false)
        case (.windows, .windows(let bound, let ready)):
            guard let owner, owner.profileIsAccessible(origin), owner.spaceIsAccessible(space.id),
                owner.matchesQuickView(
                    id: preview, page: page, source: source.id, profile: current.profile, window: scope.window)
            else { return nil }
            if !bound {
                maximize = .hidden
            } else if ready, let destinationProfile,
                case .adopt = AuxiliaryBrowsing.promotion(
                    sourceProfile: current.profile, destinationProfile: destinationProfile,
                    isQuickView: true, isMaximized: true)
            {
                maximize = .enabled
            } else {
                maximize = .disabled
            }
        default: return nil
        }
        guard DesktopProfilePicker.validLabel(hint) else { return nil }
        let frame = Frame(
            session: session, revision: 1, style: snapshot.evidence.style,
            interactive: current.interactive, closeHint: hint, maximize: maximize, split: split,
            highlighted: highlighted)
        return Opening(
            evidence: snapshot.evidence, grants: snapshot.macGrants, source: source,
            profile: current.profile, document: current.document, url: current.url, destination: target?.id,
            destinationProfile: destinationProfile, frame: frame)
    }

    func present(_ current: Source) -> Data? {
        guard active == nil, let opening = read(current),
            let bytes = try? JSONEncoder().encode(opening.frame), bytes.count <= 32 * 1024
        else {
            retire()
            return nil
        }
        if case .macOS(let sessions, _, _, _, _, _) = current.host { lifecycle = sessions }
        revision = opening.frame.revision
        active = opening
        return bytes
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard let active, read(current) == active else {
            retire()
            return nil
        }
        guard active.frame.interactive else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        let effect: Effect
        if bytes.elementsEqual((prefix + "close").utf8) {
            effect = .close(preview: preview, page: page)
        } else if bytes.elementsEqual((prefix + "maximize").utf8), active.frame.maximize == .enabled,
            let space = active.destination
        {
            effect = .maximize(preview: preview, page: page, space: space)
        } else if bytes.elementsEqual((prefix + "split").utf8), active.frame.split {
            effect = .split(preview: preview, page: page, source: active.source.id)
        } else {
            return nil
        }
        retire()
        return effect
    }
}
