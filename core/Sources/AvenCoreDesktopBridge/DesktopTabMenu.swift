import AvenCore
import Foundation

/// One ordinary sidebar row menu. Create a new owner and issue a fresh sidebar presentation
/// (scope.generation) for every opening, including another menu on the same tab.
final class DesktopTabMenu {
    typealias Scope = DesktopSpaceAccess.Scope

    enum Host: Equatable {
        case macOS(showWindow: Bool)
        // A nonzero row ticket implies the Duplicate binding exists. The detach callback
        // may be absent (nil), present but unavailable (zero), or issue a live ticket.
        case windows(row: UInt64, duplicate: Bool, window: UInt64?)
    }

    /// Admission covers the mounted, visible button and current presentation, including
    /// window ownership and competing UI. Resample native availability after dismissal.
    struct Source {
        var workspace: DesktopSpaceAccess.Source
        var host: Host
    }

    enum Effect: Equatable {
        case duplicate(space: UUID, tab: UUID)
        case window(space: UUID, tab: UUID)
        case website(DesktopWebsiteProfileMenu.Effect)
        case move(DesktopMoveMenu.Effect)
    }

    private enum Window: String, Encodable { case hidden, disabled, enabled }

    private struct Frame: Equatable, Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let window, space, presentation, tab: UUID
        let duplicate: Bool
        let newWindow: Window
        var websiteProfile: DesktopCheckedMenu.ProfileFrame?
        var moveTo: DesktopMoveMenu.Frame?
    }

    private struct Opening: Equatable {
        let evidence: DesktopSpaceAccess.Evidence
        let grants: Set<UUID>?
        let host: Host
        let row: AvenTab
        let index: Int
        let selected: UUID?
        let profile, copyProfile: UUID
        let frame: Frame
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private let tab: UUID
    private let access: DesktopSpaceAccess
    private weak var owner: DesktopWorkspace?
    private var active: Opening?
    private var website: DesktopWebsiteProfileMenu?
    private var move: DesktopMoveMenu?
    private var retired = false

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
        website?.retire()
        website = nil
        move?.retire()
        move = nil
        active = nil
        retired = true
    }

    private func read(_ source: Source) -> Opening? {
        guard Set([session, scope.window, scope.space, scope.generation, tab]).count == 5,
            let (snapshot, space, row, profile) = access.regularTab(
                tab, source: source.workspace, scope: scope, session: session),
            snapshot.workspace.selectedSpaceID == scope.space, !row.pinned, row.folderID == nil,
            row.canMoveDesktopTab, isDesktopPage(row.url), space.split(containing: tab) == nil,
            let index = space.sidebarTabRows.firstIndex(where: { $0.id == tab })
        else { return nil }

        let duplicate: Bool
        let window: Window
        let copyProfile: UUID
        switch (snapshot.evidence, source.host) {
        case (.macOS, .macOS(let showWindow)):
            // Run the store's duplicate policy on a value copy only. No selection change.
            var scratch = snapshot.workspace
            let website = scratch.websiteProfile(for: row.url, isPrivate: false)
            guard let copy = scratch.duplicateTab(tab, websiteProfile: website),
                let effective = scratch.profile(forTab: copy),
                scratch.canUseProfile(effective, inSpace: space.id), snapshot.macGrants?.contains(effective) == true
            else { return nil }
            copyProfile = effective
            duplicate = true
            window = showWindow ? .enabled : .hidden
        case (.windows, .windows(let ticket, let available, let detach)):
            guard ticket != 0, let owner else { return nil }
            let child = scope.window == owner.primaryWindowID ? nil : scope.window
            guard
                let prepared = try? owner.duplicateTab(
                    in: child, expectedSpace: space.id, tab: tab, expectedURL: nil, expectedProfile: nil, commit: false),
                prepared.value == row.url.absoluteString, owner.profileIsAccessible(prepared.profile),
                snapshot.workspace.canUseProfile(prepared.profile, inSpace: space.id)
            else { return nil }
            copyProfile = prepared.profile
            duplicate = available
            window = detach.map { $0 == 0 ? .disabled : .enabled } ?? .hidden
        default: return nil
        }
        let frame = Frame(
            session: session, revision: 1, window: scope.window, space: space.id,
            presentation: scope.generation, tab: tab, duplicate: duplicate, newWindow: window)
        return Opening(
            evidence: snapshot.evidence, grants: snapshot.macGrants, host: source.host,
            row: row, index: index, selected: space.selectedTabID, profile: profile, copyProfile: copyProfile,
            frame: frame)
    }

    func present(_ source: Source, includeMove: Bool = false, includeWebsite: Bool = false) -> Data? {
        guard !retired, active == nil, let opening = read(source) else {
            retire()
            return nil
        }
        var frame = opening.frame
        var labels = ["Duplicate"]
        if frame.newWindow != .hidden { labels.append("Show in New Window") }
        if includeWebsite, DesktopWebsiteProfileMenu.offered(for: opening.row, on: opening.evidence) {
            let child = DesktopWebsiteProfileMenu(scope: scope, access: access, tab: tab)
            website = child
            guard child.session != session, child.session != scope.generation,
                let nested = child.nestedFrame(source.workspace), nested.enabled
            else {
                retire()
                return nil
            }
            frame.websiteProfile = nested
            labels += ["Website Profile", DesktopCheckedMenu.noWebsiteRule] + nested.profiles
        }
        if includeMove {
            let child: DesktopMoveMenu
            switch source.workspace.availability {
            case .macOS(let store, _, _, _, _):
                child = DesktopMoveMenu(scope: scope, macSource: store, tab: tab)
            case .windows:
                guard let owner else {
                    retire()
                    return nil
                }
                child = DesktopMoveMenu(scope: scope, owner: owner, tab: tab)
            }
            guard child.session != session, child.session != scope.generation, child.session != website?.session,
                let nested = child.presentation(source.workspace, enclosing: labels + ["Move to"])
            else {
                retire()
                return nil
            }
            move = child
            frame.moveTo = nested.frame
        } else if !DesktopCheckedMenu.fits(labels, fixed: nil, separator: false) {
            retire()
            return nil
        }
        let limit = move != nil || website != nil ? 128 * 1024 : 4096
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= limit
        else {
            retire()
            return nil
        }
        revision = opening.frame.revision
        active = opening
        return bytes
    }

    func isCurrent(_ source: Source) -> Bool {
        validate(source, resolving: nil)
    }

    // The addressed submenu performs its own authoritative read during resolve.
    private func validate(_ source: Source, resolving child: UUID?) -> Bool {
        guard let active, read(source) == active,
            child == website?.session || website?.isCurrent(source.workspace) != false,
            child == move?.session || move?.isCurrent(source.workspace) != false
        else {
            retire()
            return false
        }
        return true
    }

    /// A proposal never transfers native ticket ownership or executes a command.
    func resolve(_ bytes: Data, current: Source) -> Effect? {
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if let website, bytes.starts(with: "1|\(website.session.uuidString)|".utf8) {
            guard validate(current, resolving: website.session) else { return nil }
            let effect = website.resolve(bytes, current: current.workspace)
            if !website.isActive { retire() }
            return effect.map(Effect.website)
        }
        if let move, bytes.starts(with: "1|\(move.session.uuidString)|".utf8) {
            guard validate(current, resolving: move.session) else { return nil }
            // Resolve rechecks the destinations. Even a Mac choice declined by the
            // store (including the current Space) consumes the whole opening.
            let effect = move.resolve(bytes, current: current.workspace)
            if move.retired { retire() }
            return effect.map(Effect.move)
        }
        guard isCurrent(current), let active else { return nil }
        if active.frame.duplicate && bytes.elementsEqual((prefix + "duplicate").utf8) {
            retire()
            return .duplicate(space: scope.space, tab: tab)
        }
        if active.frame.newWindow == .enabled && bytes.elementsEqual((prefix + "window").utf8) {
            retire()
            return .window(space: scope.space, tab: tab)
        }
        return nil
    }
}
